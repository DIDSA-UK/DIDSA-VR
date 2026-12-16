extends SceneTree
## V-7 / phase T1 (docs/feature-tree-review-2026-11-11.md), the Assembly Tree's pure model (scripts/tree/occurrence_tree_model.gd), no scene, no network:
## rows from OccurrenceResponse-shaped dicts (state flags, the path of occurrence ids), instance names "Bolt <2>" for a Part placed twice (and a plain name for one
## placed once), the state icon and hint per row, the bottom bar's actions per row kind (root, top-level, nested, missing file) with a reason when greyed, Delete's
## "edits all N placements" warning for a nested row (B3), finding a row by its path, a refresh that keeps what was expanded (B4), and the ancestors to expand for a path.
## Run: "$GODOT" --headless --path . --script res://tests/occurrence_tree_model.gd  (see tests/README.md)

const Model := preload("res://scripts/tree/occurrence_tree_model.gd")


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func ids(rows: Array) -> Array:
	return rows.map(func(r: Dictionary) -> String: return str(r["id"]))


func action(actions: Array, id: String) -> Dictionary:
	for a in actions:
		if a["id"] == id:
			return a
	return {}


func same(a, b) -> bool:
	## Deep equality that treats 1 and 1.0 alike (the vectors come from JSON).
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not same(a[k], b[k]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not same(a[i], b[i]):
				return false
		return true
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b


func first_difference(got: Array, want: Array) -> String:
	for i in maxi(got.size(), want.size()):
		if i >= got.size() or i >= want.size() or not same(got[i], want[i]):
			return "row %d: got %s want %s" % [i, JSON.stringify(got[i]) if i < got.size() else "(none)", JSON.stringify(want[i]) if i < want.size() else "(none)"]
	return ""


func run_robustness() -> void:
	## A response that is not quite the spec's shape must not crash the walks: "children": null (or absent) is no children.
	var tree := {"part_id": "r", "part_name": "R", "kind": "assembly", "children": [
		{"occurrence_id": "a", "path": ["a"], "kind": "part", "resolved_part_id": "p", "children": null, "feature_count": 0, "fixed": false, "suppressed": false, "hidden": false},
		{"occurrence_id": "b", "path": ["b"], "kind": "assembly", "resolved_part_id": "q", "feature_count": 0, "fixed": false, "suppressed": false, "hidden": false,
			"children": [{"occurrence_id": "c", "path": ["b", "c"], "kind": "part", "resolved_part_id": "p", "children": null, "fixed": false, "suppressed": false, "hidden": false}]}]}
	var rows: Array = Model.visible_rows(tree, ["b"], true, ["p"])
	var again: Array = Model.visible_rows(tree, [], false, [])
	check("a node with children null or absent: visible_rows lists it (a part row opens to its Origin, v6; no children listed), bubbles and unsaved counts still work", rows.size() == 4 and rows[1]["expandable"] and not rows[1]["open"] and rows[1]["bubble"] == null and rows[2]["expandable"] and rows[2]["open"] and rows[3]["state"] == "unsaved")
	check("...reveal, the row builder, the status carry and normalise cope too", Model.reveal_keys(tree, ["b", "c"], true) == ["b"] and Model.rows_from_tree(Model.children_of(tree), [], "r", false, []).size() == 2 and again.size() == 3)
	Model.normalise_tree(tree)
	check("normalise_tree makes every children an Array", tree["children"][0]["children"] is Array and tree["children"][1]["children"][0]["children"] is Array)
	var old := {"children": [{"occurrence_id": "a", "path": ["a"], "fixed": false, "constraint": {"status": "under_constrained"}, "children": []}]}
	var fresh := {"children": [{"occurrence_id": "a", "path": ["a"], "fixed": true, "constraint": null, "children": null}]}
	Model.carry_status(fresh, old)
	check("the status carried into a structure-only answer is dropped for a node whose fixed flag changed", fresh["children"][0]["constraint"] == null and Model.state_of(fresh["children"][0], []) == "fixed")
	Model.set_node_fixed(old, ["a"], true)
	check("a local Fix writes the flag into the held answer and drops the old constraint", old["children"][0]["fixed"] and old["children"][0]["constraint"] == null and Model.state_of(old["children"][0], []) == "fixed")


func run_names_v6() -> void:
	## E4 (vectors v6, spec 3 and 13): file-first names with the Part's name in round brackets, the root "Rover (Part 1)", and an Origin folder (three default planes) under every part row.
	var n := func(id: String, ref, part_name, extra: Dictionary = {}) -> Dictionary:
		var d := {"occurrence_id": id, "path": [id], "kind": "part", "resolved_part_id": "P" + id, "external_ref": ref, "part_name": part_name, "children": [], "feature_count": 0, "fixed": false, "suppressed": false, "hidden": false}
		d.merge(extra, true)
		return d
	check("a Part saved as bracket.didsa and named Mount plate is 'bracket (Mount plate)'; one named Bracket (case ignored) is 'bracket'; a generated Part name is the file alone",
		Model.sibling_names([n.call("a", "parts/bracket.didsa", "Mount plate")])[0]["label"] == "bracket (Mount plate)" and Model.sibling_names([n.call("a", "parts/bracket.didsa", " Bracket ")])[0]["label"] == "bracket"
		and Model.sibling_names([n.call("a", "bracket.didsa", "3f2a9c1e4b7d8a60")])[0]["label"] == "bracket")
	var twice := [n.call("a", "parts/bracket.didsa", "Mount plate", {"resolved_part_id": "P"}), n.call("b", "parts/bracket.didsa", "Mount plate", {"resolved_part_id": "P"})]
	check("placed twice the number comes after the bracket: 'bracket (Mount plate) <1>' and '<2>'", Model.sibling_names(twice).map(func(x): return x["label"]) == ["bracket (Mount plate) <1>", "bracket (Mount plate) <2>"])
	check("a name override wins and is shown as stored; without a usable file the Part's name; with neither Component N",
		Model.sibling_names([n.call("a", "bracket.didsa", "Mount plate", {"name_override": "Left"})])[0]["label"] == "Left" and Model.sibling_names([n.call("a", null, "Mount plate")])[0]["label"] == "Mount plate"
		and Model.sibling_names([n.call("a", null, "3f2a9c1e4b7d8a60")])[0]["label"] == "Component 1")
	var rover := {"part_id": "r", "part_name": "Part 1", "kind": "assembly", "children": []}
	check("the root row of a document Rover.didsa reads 'Rover (Part 1)'; the same name or a generated one reads the document's alone; none reads the Part's",
		Model.visible_rows(rover, [], true, [], {}, {"document_name": "Rover"})[0]["label"] == "Rover (Part 1)" and Model.visible_rows({"part_id": "r", "part_name": "rover", "children": []}, [], true, [], {}, {"document_name": "Rover"})[0]["label"] == "Rover"
		and Model.visible_rows(rover, [], true, [])[0]["label"] == "Part 1")
	# a part with no features opens to Origin (and nothing else); a sub-assembly row has none until it is the live row
	var tree := {"part_id": "r", "part_name": "Rover", "kind": "assembly", "children": [
		n.call("p", "plate.didsa", "Plate"),
		{"occurrence_id": "s", "path": ["s"], "kind": "assembly", "resolved_part_id": "S", "external_ref": "sub.didsa", "part_name": "Sub", "feature_count": 0, "fixed": false, "suppressed": false, "hidden": false,
			"children": [n.call("q", "pin.didsa", "Pin", {"path": ["s", "q"]})]}]}
	var closed: Array = Model.visible_rows(tree, ["s"], true, [])
	check("a part row with no features can open (a chevron) before it is opened; an assembly row's opens to its children only", closed[1]["kind"] == "part" and closed[1]["expandable"] and not closed[1]["open"] and closed[2]["kind"] == "assembly"
		and closed.map(func(r): return r["kind"]) == ["root", "part", "assembly", "part"] and closed[3]["expandable"])
	var opened: Array = Model.visible_rows(tree, ["p", "p#origin"], true, [])
	check("opened, a part with no features lists its Origin folder (count 7, v7) and the point, the three axes and the three default planes, nothing else",
		opened.map(func(r): return r["kind"]) == ["root", "part", "origin_folder", "origin_point", "origin_axis", "origin_axis", "origin_axis", "default_plane", "default_plane", "default_plane", "assembly"]
		and opened[2]["key"] == "p#origin" and opened[2]["count"] == 7 and opened[2]["depth"] == 2
		and opened.slice(3, 10).map(func(r): return r["label"]) == ["Origin point", "X axis", "Y axis", "Z axis", "XY plane", "XZ plane", "YZ plane"]
		and opened.slice(3, 10).map(func(r): return r["key"]) == ["p#point:origin", "p#axis:x", "p#axis:y", "p#axis:z", "p#plane:xy", "p#plane:xz", "p#plane:yz"])
	check("...read-only: an item's state is none and it is not hidden, whatever the live part's items are", opened.slice(3, 10).all(func(r): return r["state"] == "none" and not r["hidden"]))
	var nested: Array = Model.visible_rows(tree, ["s", "s/q", "s/q#origin"], true, [])
	check("a part under a sub-assembly gets its Origin too, at its own depth", nested.map(func(r): return r["key"]) == ["", "p", "s", "s/q", "s/q#origin", "s/q#point:origin", "s/q#axis:x", "s/q#axis:y", "s/q#axis:z", "s/q#plane:xy", "s/q#plane:xz", "s/q#plane:yz"] and nested[5]["depth"] == 4)
	var with_live: Array = Model.visible_rows(tree, ["p", "p#origin", "s", "s/q", "s/q#origin"], true, [], {}, {"live": {"key": "s/q", "features": [], "origin_items_hidden": {"xy": true, "x": true, "xz": false}}})
	var by_key := {}
	for r in with_live:
		by_key[r["key"]] = r
	check("with a live part elsewhere, only its items read hidden (a missing key is false); the other part's Origin items stay read-only (never hidden)", by_key["s/q#plane:xy"]["hidden"] and by_key["s/q#plane:xy"]["state"] == "hidden" and not by_key["p#plane:xy"]["hidden"] and by_key["p#plane:xy"]["state"] == "none"
		and by_key["s/q#axis:x"]["hidden"] and by_key["s/q#axis:x"]["state"] == "hidden" and not by_key["s/q#axis:y"]["hidden"] and not by_key["s/q#point:origin"]["hidden"] and not by_key["p#axis:x"]["hidden"] and not by_key["p#point:origin"]["hidden"])
	check("the old input name is ignored (renamed in v7): default_planes_hidden hides nothing", not Model.visible_rows(tree, ["s", "s/q", "s/q#origin"], true, [], {}, {"live": {"key": "s/q", "features": [], "default_planes_hidden": {"xy": true}}}).any(func(r): return bool(r["hidden"])))
	var kept: Array = Model.restore_open_keys(tree, ["p", "p#origin", "s", "x#origin"])
	check("a part row's Origin key is a remembered open key; one for a row that is not there is dropped", kept == ["p", "p#origin", "s"])
	var found: Dictionary = Model.filtered_rows(tree, "xy", [], true, [])
	check("a filter on a default plane's name lists every part row with its Origin open (spec 13), the Origin folder never matches", found["rows"].filter(func(r): return r["match"]).map(func(r): return r["key"]) == ["p#plane:xy", "s/q#plane:xy"]
		and found["rows"].filter(func(r): return r["kind"] == "origin_folder" and not r["match"]).size() == 2)
	var axes: Dictionary = Model.filtered_rows(tree, "axis", [], true, [])
	check("a filter on \"axis\" lists the three axes of every part row with its Origin open, and \"origin\" the origin point rows, never the folders (v7)", axes["rows"].filter(func(r): return r["match"]).map(func(r): return r["key"])
		== ["p#axis:x", "p#axis:y", "p#axis:z", "s/q#axis:x", "s/q#axis:y", "s/q#axis:z"]
		and Model.filtered_rows(tree, "origin", [], true, [])["rows"].filter(func(r): return r["match"]).map(func(r): return r["key"]) == ["p#point:origin", "s/q#point:origin"])
	var kept_items: Array = Model.restore_open_keys(tree, ["p#origin", "p#axis:x", "p#point:origin", "p#plane:xy"])
	check("a stored axis, point or plane key is never an open key (v7), the Origin folder's is", kept_items == ["p#origin"])


const SKIPPED_KINDS := [] ## kinds this model does not implement, skipped by name, never by default (D9: vectors v5, still true of v6; every kind runs, so nothing is skipped)


func run_vectors() -> void:
	## tests/fixtures/assembly_tree_vectors.json: DIDSA-CAD's golden vectors for docs/assembly-tree/spec.md, copied unchanged (tests/fixtures/README.md).
	var f := FileAccess.open("res://tests/fixtures/assembly_tree_vectors.json", FileAccess.READ)
	var doc: Dictionary = JSON.parse_string(f.get_as_text())
	check("the vectors file is the version this model implements, with the same state order", int(doc["version"]) == 7 and doc["states"] == Model.STATES)
	var failed := 0
	var ran := {}
	var skipped := 0
	for c in doc["cases"]:
		var kind: String = c["kind"]
		if SKIPPED_KINDS.has(kind):
			skipped += 1
			continue
		var tree: Dictionary = doc["trees"].get(c.get("tree", ""), {}) # (mate_names and pattern_names take a listing, not a tree)
		var ok := false
		var diff := ""
		match kind:
			"rows", "root_name":
				var got: Array = Model.visible_rows(tree, c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c["features"], {"document_name": str(c.get("document_name", ""))})
				diff = first_difference(got, c["expected"])
				ok = diff == ""
			"user_folders":
				var uf_opts := {"document_name": str(c.get("document_name", "")), "items": c.get("items", {})}
				if c.get("live") != null:
					uf_opts["live"] = c["live"]
				var got_uf: Array = Model.visible_rows(tree, c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c.get("features", {}), uf_opts)
				diff = first_difference(got_uf, c["expected"])
				ok = diff == ""
			"user_folders_filter":
				var uff: Dictionary = Model.filtered_rows(tree, c["query"], c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c.get("features", {}), c.get("live", {}), c.get("items", {}), str(c.get("document_name", "")))
				diff = first_difference(uff["rows"], c["expected"]["rows"])
				if diff == "" and not same(uff["unknown"], c["expected"]["unknown"]):
					diff = "unknown: got %s want %s" % [JSON.stringify(uff["unknown"]), JSON.stringify(c["expected"]["unknown"])]
				ok = diff == ""
			"user_folders_restore":
				var uf_kept: Array = Model.restore_open_keys(tree, c["stored"], int(c["limit"]), c.get("live", {}))
				ok = same(uf_kept, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(uf_kept), JSON.stringify(c["expected"])]
			"user_folders_reveal":
				var uf_keys: Array = Model.reveal_keys(tree, c["path"], bool(c["grouping"]))
				ok = same(uf_keys, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(uf_keys), JSON.stringify(c["expected"])]
			"live_part":
				var live_got: Array = Model.visible_rows(tree, c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c["features"], {"live": c["live"], "document_name": str(c.get("document_name", ""))})
				diff = first_difference(live_got, c["expected"])
				ok = diff == ""
			"live_part_filter":
				var live_res: Dictionary = Model.filtered_rows(tree, c["query"], c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c.get("features", {}), c["live"], {}, str(c.get("document_name", "")))
				diff = first_difference(live_res["rows"], c["expected"]["rows"])
				if diff == "" and not same(live_res["unknown"], c["expected"]["unknown"]):
					diff = "unknown: got %s want %s" % [JSON.stringify(live_res["unknown"]), JSON.stringify(c["expected"]["unknown"])]
				ok = diff == ""
			"live_part_restore":
				var live_kept: Array = Model.restore_open_keys(tree, c["stored"], int(c["limit"]), c["live"])
				ok = same(live_kept, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(live_kept), JSON.stringify(c["expected"])]
			"mate_names":
				var mn: Array = Model.mate_names(c["mates"])
				ok = same(mn, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(mn), JSON.stringify(c["expected"])]
			"pattern_names":
				var pn: Array = Model.pattern_names(c["patterns"])
				ok = same(pn, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(pn), JSON.stringify(c["expected"])]
			"reveal":
				var keys: Array = Model.reveal_keys(tree, c["path"], bool(c["grouping"]))
				ok = same(keys, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(keys), JSON.stringify(c["expected"])]
			"filter":
				var res: Dictionary = Model.filtered_rows(tree, c["query"], c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c.get("features", {}), {}, {}, str(c.get("document_name", "")))
				diff = first_difference(res["rows"], c["expected"]["rows"])
				if diff == "" and not same(res["unknown"], c["expected"]["unknown"]):
					diff = "unknown: got %s want %s" % [JSON.stringify(res["unknown"]), JSON.stringify(c["expected"]["unknown"])]
				ok = diff == ""
			"level_folders":
				var lf_got: Array = Model.visible_rows(tree, c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c["features"], {"items": c["items"], "document_name": str(c.get("document_name", ""))})
				diff = first_difference(lf_got, c["expected"])
				ok = diff == ""
			"level_folders_filter":
				var lf_res: Dictionary = Model.filtered_rows(tree, c["query"], c["open"], bool(c["grouping"]), c["unsaved_part_ids"], c.get("features", {}), {}, c["items"], str(c.get("document_name", "")))
				diff = first_difference(lf_res["rows"], c["expected"]["rows"])
				if diff == "" and not same(lf_res["unknown"], c["expected"]["unknown"]):
					diff = "unknown: got %s want %s" % [JSON.stringify(lf_res["unknown"]), JSON.stringify(c["expected"]["unknown"])]
				ok = diff == ""
			"level_folders_restore", "restore":
				var kept: Array = Model.restore_open_keys(tree, c["stored"], int(c["limit"]))
				ok = same(kept, c["expected"])
				diff = "got %s want %s" % [JSON.stringify(kept), JSON.stringify(c["expected"])]
			_:
				diff = "unknown case kind %s (spec 9: a client fails on a kind it does not know)" % kind
		ran[kind] = int(ran.get(kind, 0)) + 1
		if not ok:
			failed += 1
			print("VECTOR FAILED ", c["name"], ": ", diff)
		check("vector %s" % c["name"], ok)
	var wanted := {"rows": 30, "reveal": 6, "filter": 36, "restore": 8, "live_part": 26, "live_part_filter": 21, "live_part_restore": 6, "level_folders": 7, "level_folders_filter": 11,
		"level_folders_restore": 2, "root_name": 16, "mate_names": 1, "pattern_names": 1, "user_folders": 9, "user_folders_filter": 6, "user_folders_restore": 1, "user_folders_reveal": 4} ## the cases per kind in version 7: a kind that silently ran fewer fails here
	var counts_ok := true
	for kind in wanted:
		if int(ran.get(kind, 0)) < int(wanted[kind]):
			counts_ok = false
			print("VECTOR KIND SHORT ", kind, ": ran ", ran.get(kind, 0), " want ", wanted[kind])
	check("every one of the %d vector cases run passes (every v7 kind: rows, reveal, filter, restore, live_part x3, level_folders x3, user_folders x4, root_name, mate_names, pattern_names; %d skipped by name)" % [doc["cases"].size() - skipped, skipped], failed == 0 and skipped == 0 and counts_ok)


func _initialize() -> void:
	var occ := [
		{"id": "a1", "resolved_part_id": "BOLT", "name_override": null, "fixed": false, "hidden": false, "suppressed": false},
		{"id": "a2", "resolved_part_id": "BOLT", "name_override": null, "fixed": true, "hidden": false, "suppressed": false},
		{"id": "a3", "resolved_part_id": "PLATE", "name_override": "Base plate", "fixed": false, "hidden": true, "suppressed": false},
		{"id": "a4", "resolved_part_id": null, "name_override": null, "fixed": false, "hidden": false, "suppressed": true},
	]
	var rows: Array = Model.rows_from_occurrences(occ, ["s1"])
	check("rows keep the order, the flags and a path under their parent's", ids(rows) == ["a1", "a2", "a3", "a4"] and rows[1]["fixed"] and rows[2]["backend_hidden"] and rows[3]["suppressed"] and rows[0]["path"] == ["s1", "a1"])
	check("a name override is the name; otherwise a placeholder until the Part's name arrives", rows[2]["name"] == "Base plate" and rows[2]["named"] and rows[0]["name"] == "Component 1" and not rows[0]["named"])
	check("an occurrence with no resolved Part is a missing-file row", rows[3]["missing"] and not rows[0]["missing"])

	var unnamed: Array = Model.rows_from_occurrences([occ[0], occ[1]], [])
	Model.apply_instance_names(unnamed)
	check("two placements of a Part whose name is not known yet keep their placeholders without an <n> suffix", unnamed[0]["name"] == "Component 1" and unnamed[1]["name"] == "Component 2")
	rows[0]["base_name"] = "Bolt"
	rows[1]["base_name"] = "Bolt"
	rows[0]["placeholder"] = false
	rows[1]["placeholder"] = false
	Model.apply_instance_names(rows)
	check("the same Part placed twice is told apart: Bolt <1>, Bolt <2>", rows[0]["name"] == "Bolt <1>" and rows[1]["name"] == "Bolt <2>")
	check("...a named or single placement keeps its plain name", rows[2]["name"] == "Base plate")
	var two_named: Array = Model.rows_from_occurrences([{"id": "n1", "resolved_part_id": "BOLT", "name_override": "Left"}, {"id": "n2", "resolved_part_id": "BOLT", "name_override": "Right"}], [])
	Model.apply_instance_names(two_named)
	check("...two placements the user named themselves keep their own names", two_named[0]["name"] == "Left" and two_named[1]["name"] == "Right")
	var single: Array = Model.rows_from_occurrences([occ[0]], [])
	single[0]["base_name"] = "Bolt"
	single[0]["placeholder"] = false
	single[0]["name"] = "Bolt <1>" # (stale from an earlier list)
	Model.apply_instance_names(single)
	check("...a Part now placed once goes back to its plain name", single[0]["name"] == "Bolt")

	check("kinds: the root row, a top-level row, a nested row, a missing file", Model.kind_of({"id": ""}) == "root" and Model.kind_of(rows[0]) == "nested" and Model.kind_of(Model.rows_from_occurrences([occ[0]], [])[0]) == "top" and Model.kind_of(rows[3]) == "missing")

	check("the state icon: pin for fixed, the constraint status when known, a warning for a missing file, none for a free part",
		Model.state_icon(rows[1]) == "pin" and Model.state_icon(rows[0]) == "" and Model.state_icon(rows[3]) == "warning"
		and Model.state_icon({"status": "fully_constrained"}) == "lock" and Model.state_icon({"status": "under_constrained"}) == "lock_open"
		and Model.state_icon({"status": "over_constrained"}) == "warning" and Model.state_icon({"status": "fixed"}) == "pin" and Model.state_icon({"status": "", "fixed": true}) == "pin")
	# M5: rigid sets (`rigid_set` = the set's lead occurrence id)
	var set_rows := [{"id": "a", "name": "Plate", "rigid_set": "a"}, {"id": "b", "name": "Bolt", "rigid_set": "a"}, {"id": "c", "name": "Cover", "rigid_set": "a"}, {"id": "d", "name": "Loose", "rigid_set": ""}, {"id": "e", "name": "Arm", "rigid_set": "e"}, {"id": "f", "name": "Pin", "rigid_set": "e"}]
	check("the lead of a rigid set says how many parts move with it, the others name the lead, a loose part says nothing", Model.set_note(set_rows, set_rows[0]) == "moves with 2 other parts" and Model.set_note(set_rows, set_rows[1]) == "moves with Plate" and Model.set_note(set_rows, set_rows[3]) == "" and Model.set_note(set_rows, set_rows[4]) == "moves with 1 other part")
	check("one colour slot per set at a level, in id order; none outside a set", Model.set_colour_index(set_rows, "a") == 0 and Model.set_colour_index(set_rows, "e") == 1 and Model.set_colour_index(set_rows, "") == -1)
	check("the state hint names the state, with the DOF when it is under-constrained", Model.state_hint({"status": "under_constrained"}, 2) == "under-constrained (2 DOF)" and Model.state_hint(rows[3]) == "missing file" and Model.state_hint({"fixed": true}) == "fixed" and Model.state_hint({}) == "")

	var ctx := {"has_nodes": true, "hidden": false, "room_text": "Room"}
	var nested: Array = Model.actions_for(rows[0], ctx)
	check("a nested row gets Fix, Hide, Isolate, Mate to origin, Rename, Room and Delete, in that order", nested.map(func(a): return a["id"]) == ["fix", "hide", "isolate", "mate_origin", "rename", "room", "delete"] and action(nested, "fix")["label"] == "Fix")
	check("a fixed row's action reads Float; a hidden row's reads Show", action(Model.actions_for(rows[1], ctx), "fix")["label"] == "Float" and action(Model.actions_for(rows[0], {"has_nodes": true, "hidden": true}), "hide")["label"] == "Show")
	var root_actions: Array = Model.actions_for({"id": "", "path": []}, {"has_nodes": true})
	check("the root row can't be fixed, renamed or deleted, and says why; it can be hidden and isolated", not action(root_actions, "fix")["enabled"] and str(action(root_actions, "fix")["why"]) != "" and not action(root_actions, "rename")["enabled"] and not action(root_actions, "delete")["enabled"] and action(root_actions, "hide")["enabled"] and action(root_actions, "isolate")["enabled"] and action(root_actions, "room").is_empty())
	var missing_actions: Array = Model.actions_for(rows[3], {})
	check("a missing-file row can only be deleted; the rest is greyed with a reason", action(missing_actions, "delete")["enabled"] and not action(missing_actions, "fix")["enabled"] and str(action(missing_actions, "fix")["why"]).contains("missing") and not action(missing_actions, "hide")["enabled"] and str(action(missing_actions, "hide")["why"]) != "")

	check("Delete's hint: an unreadable placement count (-1) on a nested row says so instead of staying silent; a readable one does not (the review's finding)", Model.delete_hint(Model.rows_from_occurrences([occ[0]], [])[0], -1) == "" and Model.delete_hint(rows[0], -1).contains("could not check") and Model.delete_hint(rows[0], 3) == "Delete edits all 3 placements of its assembly" and Model.delete_hint(rows[0], 1) == "")
	check("Delete on a nested row warns that it edits every placement; a top-level row or a single placement does not", Model.delete_warning(rows[0], 3) == "edits all 3 placements of its assembly" and Model.delete_warning(rows[0], 1) == "" and Model.delete_warning(Model.rows_from_occurrences([occ[0]], [])[0], 3) == "")

	# find by path, and a refresh that keeps what was expanded
	var tree := Model.rows_from_occurrences([{"id": "s1", "resolved_part_id": "S"}, {"id": "s2", "resolved_part_id": "S"}], [])
	tree[0]["children"] = Model.rows_from_occurrences([{"id": "k1", "resolved_part_id": "K"}], ["s1"])
	tree[1]["children"] = Model.rows_from_occurrences([{"id": "k1", "resolved_part_id": "K"}], ["s2"])
	tree[0]["expanded"] = true
	check("two placements of one sub-assembly: the same child id has two different rows, found by their paths (B1)", Model.find_row(tree, ["s1", "k1"])["path"] == ["s1", "k1"] and Model.find_row(tree, ["s2", "k1"])["path"] == ["s2", "k1"] and Model.find_row(tree, ["s1", "k1"]) != Model.find_row(tree, ["s2", "k1"]))
	check("a path that is not fetched or does not exist is not found", Model.find_row(tree, ["s1", "zz"]).is_empty() and Model.find_row(tree, ["s3"]).is_empty())
	var fresh := Model.rows_from_occurrences([{"id": "s1", "resolved_part_id": "S"}, {"id": "s2", "resolved_part_id": "S"}, {"id": "s3", "resolved_part_id": "S"}], [])
	tree[0]["base_name"] = "Drive"
	tree[0]["named"] = true
	var merged := Model.merge_children(tree, fresh)
	check("a refreshed level keeps the expanded rows, their fetched children and their names, and adds the new row (B4)", merged[0]["expanded"] and merged[0]["children"] != null and merged[0]["name"] == "Drive" and not merged[1]["expanded"] and merged.size() == 3 and merged[2]["children"] == null)
	var swapped := Model.rows_from_occurrences([{"id": "s1", "resolved_part_id": "OTHER"}], [])
	check("...unless the occurrence now places a different Part", not Model.merge_children(tree, swapped)[0]["expanded"])

	check("ancestors to expand for a path: the root and each level above it", Model.ancestors_paths(["s1", "k1", "kb"]) == [[], ["s1"], ["s1", "k1"]] and Model.ancestors_paths([]).is_empty())
	check("a path's key", Model.path_key(["s1", "k1"]) == "s1/k1" and Model.path_key([]) == "")
	var q := Model.parse_query("a\u00a0b\u3000:Errors\u2003x\t\u2028y  :Foo\u202f:foo a")
	check("B7: a query splits on the Unicode whitespace Python's str.split() does (no-break, ideographic, em and narrow spaces, line separator), words once, tokens lower-cased", q["terms"] == ["a", "b", "x", "y"] and q["tokens"] == [":errors"] and q["unknown"] == [":foo"])
	check("...and a query of only such spaces is no filter", Model.filtered_rows({"part_id": "r", "part_name": "R", "children": []}, "\u00a0 \u3000", [], true, [])["rows"].size() == 1)
	run_robustness()
	run_names_v6()
	run_vectors()
	quit(0)
