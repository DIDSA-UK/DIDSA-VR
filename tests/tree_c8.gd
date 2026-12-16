extends SceneTree
## Tree C8 (docs/assembly-tree-overhaul-scope.md 12.6): the design table's BUILD tab is the live part (spec 13) on the shared list, its actions in the bottom bar.
## Pure: BuildTree.live_part (the live input from the table's data), Model.build_actions per row kind. Scene (fake backend): the bar for a feature, a body, a default
## plane and a folder; a lost reference is red with its reason in the bar; a hidden feature's body keeps a hidden row; Find on the live rows.
## Run: "$GODOT" --headless --path . --script res://tests/tree_c8.gd  (see tests/README.md)

const Rig := preload("res://tests/helpers/table_rig.gd")
const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")


func check(what: String, ok: bool) -> void:
	print("SMOKE ", what, ": ", ok)


func ids(actions: Array) -> Array:
	return actions.map(func(a): return a["id"])


func bar_button(table, text: String) -> Button:
	for b in table.tree._bar_buttons.get_children():
		if (b as Button).text == text:
			return b
	return null


func line_of(table, prefix: String) -> HBoxContainer:
	for line in table.tree.visible_lines():
		var nb: Button = line.get_child(2)
		if nb.visible and nb.text.begins_with(prefix):
			return line
	return null


func _initialize() -> void:
	# --- pure: the live input
	var features := [
		{"type": "sketch", "id": "sk"}, {"type": "extrude", "id": "ex"},
		{"type": "chamfer", "id": "ch", "lost_references": ["edge_refs[1]"], "moved_references": []},
		{"type": "fillet", "id": "fi", "moved_references": ["edge_refs[0]"]},
		{"type": "extrude", "id": "ex2"}, {"type": "create_plane", "id": "pl"}]
	var names := BuildTree.names(features)
	var live := BuildTree.live_part(features, names, ["ex", "ex#2"], ["sk", "ex2"], ["fi"], true)
	var by_id := {}
	for f in live["features"]:
		by_id[f["id"]] = f
	check("live_part: features in build order with their names and types", live["features"].map(func(f): return f["label"]) == ["Sketch 1", "Extrude 1", "Chamfer 1", "Fillet 1", "Extrude 2", "Plane 1"] and by_id["pl"]["type"] == "create_plane")
	check("...a lost reference carries its words, a moved one is a flag, rolled back and hidden come from the lists", by_id["ch"]["lost_reference"] == "lost reference" and by_id["ex"]["lost_reference"] == null and by_id["fi"]["moved_reference"] and by_id["fi"]["rolled_back"] and by_id["sk"]["hidden"])
	check("...bodies come from the mesh ids (a split body keeps its id), and a hidden feature that makes a body has a hidden row of its own", live["bodies"].map(func(b): return b["id"]) == ["ex", "ex#2", "ex2"] and live["bodies"][2]["hidden"] and not live["bodies"][0]["hidden"] and live["bodies"].map(func(b): return b["label"]) == ["Body 1", "Body 2", "Body 3"])
	check("...the three reference planes carry the one flag, the origin point and axes the other (v7: origin_items_hidden)", live["origin_items_hidden"] == {"origin": false, "x": false, "y": false, "z": false, "xy": true, "xz": true, "yz": true} and live["key"] == "" and not live.has("default_planes_hidden"))
	check("...and with the \"Origin, axes\" switch off the four carry it, the planes theirs", BuildTree.live_part(features, names, ["ex"], [], [], false, true)["origin_items_hidden"] == {"origin": true, "x": true, "y": true, "z": true, "xy": false, "xz": false, "yz": false})
	var two := [{"type": "extrude", "id": "a"}, {"type": "extrude", "id": "b"}, {"type": "fillet", "id": "f"}]
	var shown := BuildTree.live_part(two, BuildTree.names(two), ["a", "b"], [], [], false)
	var a_hidden := BuildTree.live_part(two, BuildTree.names(two), ["b"], ["a"], [], false)
	check("review: hiding a feature never renames the bodies (numbered in build order: a stays Body 1 while hidden)", shown["bodies"].map(func(b): return b["label"]) == ["Body 1", "Body 2"] and a_hidden["bodies"].map(func(b): return [b["id"], b["label"], b["hidden"]]) == [["a", "Body 1", true], ["b", "Body 2", false]])
	var f_hidden := BuildTree.live_part(two, BuildTree.names(two), ["a", "b"], ["f"], [], false)
	check("review: a hidden fillet (it changes a body, it makes none) leaves no hidden Body row; a hidden cut neither", f_hidden["bodies"].size() == 2 and BuildTree.live_part([{"type": "extrude", "id": "c", "extrude_type": "cut"}], ["Extrude 1"], [], ["c"], [], false)["bodies"].is_empty())
	var cuts := [{"type": "revolve", "id": "r", "mode": "cut"}, {"type": "loft", "id": "l", "mode": "cut"}, {"type": "sweep", "id": "w", "mode": "cut"}, {"type": "revolve", "id": "r2", "mode": "boss"}]
	check("review: a hidden revolve, loft or sweep in cut mode leaves no Body row either (their flag is `mode`); a boss one does", BuildTree.live_part(cuts, BuildTree.names(cuts), [], ["r", "l", "w", "r2"], [], false)["bodies"].map(func(b): return b["id"]) == ["r2"])
	var rows: Array
	rows = Model.visible_rows({"part_id": "P", "part_name": "Part", "kind": "part", "children": []}, ["#origin", "#bodies", "#planes"], false, [], {}, {"live": live})
	check("the model lists them (X11, vectors v4): root, Origin (the point, 3 axes and 3 default planes) first, Bodies (3), Planes (the 1 plane feature only), then the seven features, the rollback bar before the first rolled-back one (D9)", rows.map(func(r): return r["kind"]) == ["root", "origin_folder", "origin_point", "origin_axis", "origin_axis", "origin_axis", "default_plane", "default_plane", "default_plane", "bodies_folder", "body", "body", "body", "planes_folder", "feature", "feature", "feature", "feature", "rollback_bar", "feature", "feature", "feature"] and rows[1]["count"] == 7 and rows[13]["kind"] == "planes_folder" and rows[13]["count"] == 1 and rows[1]["key"] == "#origin")

	# --- pure: the bar's actions
	var feature_row := {"kind": "feature", "hidden": false}
	var fa := Model.build_actions(feature_row, {"filters_ok": true, "can_edit": true, "fixable": true, "lines": "on", "last": false})
	check("a feature: Edit, Fix (flagged only), Lines (picking only), Hide, Roll back, Delete", ids(fa) == ["edit", "fix", "lines", "hide", "rollback", "delete"] and Model.build_actions(feature_row, {"filters_ok": true, "can_edit": true}).map(func(a): return a["id"]) == ["edit", "hide", "rollback", "delete"])
	var last := Model.build_actions({"kind": "feature", "hidden": true}, {"filters_ok": true, "last": true})
	check("...the last feature can't roll back (with a reason), a hidden one offers Show, Edit is greyed when nothing can change", not last[2]["enabled"] and str(last[2]["why"]) != "" and last[1]["label"] == "Show" and not last[0]["enabled"])
	check("...Roll forward on the rollback point, Sure? once armed; an old backend greys Hide and Roll back with the reason", Model.build_actions(feature_row, {"filters_ok": true, "rolled_here": true, "last": true, "armed": true}).map(func(a): return a["label"]) == ["Edit", "Hide", "Roll forward", "Sure?"] and not Model.build_actions(feature_row, {"filters_ok": false})[1]["enabled"] and Model.build_actions(feature_row, {"filters_ok": false})[1]["why"] == Model.OLD_BACKEND_WHY)
	check("a body: Hide / Show only (it hides the feature that made it); a default plane: Hide / Show", ids(Model.build_actions({"kind": "body", "hidden": false}, {"filters_ok": true})) == ["hide"] and Model.build_actions({"kind": "default_plane", "hidden": true}, {})[0]["label"] == "Show" and Model.build_actions({"kind": "origin_axis", "hidden": false}, {})[0]["label"] == "Hide" and Model.build_actions({"kind": "origin_point", "hidden": true}, {})[0]["label"] == "Show")
	check("a folder: Hide when all of its kind shows, else Show; greyed with nothing of the kind", Model.build_actions({"kind": "bodies_folder"}, {"filters_ok": true, "category": "all"})[0]["label"] == "Hide" and Model.build_actions({"kind": "bodies_folder"}, {"filters_ok": true, "category": "some"})[0]["label"] == "Show" and not Model.build_actions({"kind": "surfaces_folder"}, {"filters_ok": true, "category": ""})[0]["enabled"])
	check("the part's own row: Rename, the Sketches' Hide / Show when it has sketches, Hide all / Show all", ids(Model.build_actions({"kind": "root"}, {"can_rename": true, "has_sketches": true, "any_visible": true})) == ["rename", "sketches", "hide_all"] and Model.build_actions({"kind": "root"}, {"any_visible": false})[1]["label"] == "Show all")

	# --- scene
	var rig = Rig.new()
	await rig.boot(self)
	var table = rig.table
	var fake = rig.fake
	fake.filtered_mesh_bytes = fake.mesh_bytes
	fake.feature_rows = {"PART_BOX": [
		{"type": "sketch", "id": "sk_a", "sketch_id": "sA", "plane_feature_id": null},
		{"type": "extrude", "id": "ex_a", "sketch_feature_id": "sk_a", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 12.0},
		{"type": "chamfer", "id": "ch_a", "edge_refs": [{"body_id": "ex_a", "shape_type": "edge", "index": 3}], "distance": 2.0, "lost_references": ["edge_refs[0]"], "moved_references": []},
		{"type": "fillet", "id": "fi_a", "edge_refs": [{"body_id": "ex_a", "shape_type": "edge", "index": 1}], "radius": 1.0, "lost_references": [], "moved_references": ["edge_refs[0]"]},
	]}
	rig.main.visibility_ruled_parts.clear()
	await table.build.reload()
	table.tree.show_tab("build")
	await rig.frames(3)
	var tree = table.tree
	line_of(table, "Extrude 1").get_child(2).pressed.emit()
	await rig.frames(3)
	var texts: Array = table.tree._bar_buttons.get_children().map(func(b): return b.text)
	check("selecting an extrude puts Edit, Hide, Roll back and Delete in the bottom bar (%s)" % str(texts), texts == ["Edit", "Hide", "Roll back", "Delete"])
	line_of(table, "Chamfer 1").get_child(2).pressed.emit()
	await rig.frames(3)
	check("a lost reference: the row is red, the bar's line is red and says why, and Fix is offered", line_of(table, "Chamfer 1").get_child(2).get_theme_color("font_color") == tree.tokens.danger and tree._bar_hint.get_theme_color("font_color") == tree.tokens.danger and tree._bar_hint.text.contains("lost reference") and bar_button(table, "Fix") != null)
	line_of(table, "Fillet 1").get_child(2).pressed.emit()
	await rig.frames(3)
	check("a moved reference reads amber in the bar", tree._bar_hint.get_theme_color("font_color") == tree.tokens.warn and tree._bar_hint.text.contains("may have moved") and bar_button(table, "Fix") != null)
	# the Origin folder (the three default planes, X11) and a default plane
	tree._build_open["#origin"] = true
	tree._rebuild_rows()
	await rig.frames(2)
	line_of(table, "XY plane").get_child(2).pressed.emit()
	await rig.frames(3)
	texts = tree._bar_buttons.get_children().map(func(b): return b.text)
	check("a default plane's bar offers Hide / Show for the reference planes (they start hidden: Show), no Edit or Delete (%s)" % str(texts), texts == ["Show"] and tree._bar_hint.text.contains("together"))
	bar_button(table, "Show").pressed.emit()
	await rig.frames(4)
	check("...pressing it shows the three reference planes and the bar then offers Hide", table.build.visibility.is_on(preload("res://scripts/design_table/visibility.gd").REFERENCE_PLANES) and bar_button(table, "Hide") != null)
	# the selection follows a pick in 3D or the drawer (build.select) after a folder row was pressed
	line_of(table, "Origin").get_child(2).pressed.emit()
	await rig.frames(3)
	check("review: a folder row pressed is the selection (its Hide / Show in the bar)", bar_button(table, "Edit") == null and tree._bar_hint.text.begins_with("Origin"))
	check("X11, v7: with the planes shown and the point and axes still off the Origin folder's bar offers Show (half of its seven items are shown); Planes is not listed (no plane feature)", bar_button(table, "Show") != null and line_of(table, "Planes") == null)
	bar_button(table, "Show").pressed.emit()
	await rig.frames(4)
	var vis_script = preload("res://scripts/design_table/visibility.gd")
	check("...pressing it shows the point and the axes too (the drawer's other switch), and the bar then offers Hide", table.build.visibility.is_on(vis_script.ORIGIN_AXES) and table.build.visibility.is_on(vis_script.REFERENCE_PLANES) and bar_button(table, "Hide") != null)
	bar_button(table, "Hide").pressed.emit()
	await rig.frames(4)
	check("...Hide hides all seven and the bar offers Show", not table.build.visibility.is_on(vis_script.REFERENCE_PLANES) and not table.build.visibility.is_on(vis_script.ORIGIN_AXES) and bar_button(table, "Show") != null)
	table.build.select("ex_a")
	await rig.frames(3)
	check("...then a feature selected from outside the list (a 3D pick, the drawer) takes the bar back (Edit is there, the folder no longer reads selected)", bar_button(table, "Edit") != null and not line_of(table, "Origin").get_child(2).button_pressed)
	# C8-3: a `changed` that is not a new selection keeps a folder pressed while a feature is still selected; a new selection clears it
	tree._build_key = "#origin"
	table.build.changed.emit()
	await rig.frames(2)
	check("X11, C8-3: any other change with the feature still selected keeps the pressed folder (%s)" % tree._build_key, tree._build_key == "#origin")
	table.build.select("ch_a")
	await rig.frames(2)
	check("...a different feature selected clears it", tree._build_key == tree.NO_KEY)
	table.build.select("ex_a")
	await rig.frames(2)
	# a body
	tree._build_open["#bodies"] = true
	tree._rebuild_rows()
	await rig.frames(2)
	var body_line := line_of(table, "Body 1")
	if body_line != null:
		body_line.get_child(2).pressed.emit()
		await rig.frames(3)
		texts = tree._bar_buttons.get_children().map(func(b): return b.text)
		check("a body's bar is Hide (the feature that made it) (%s)" % str(texts), texts == ["Hide"] and table.build.selected_body != "")
	else:
		check("the part's body is listed in the open Bodies folder", false)
	# Find on the live rows
	tree.set_query(":errors")
	await rig.frames(3)
	var listed: Array = tree._build_srows.filter(func(r): return bool(r["match"])).map(func(r): return r["label"])
	check("Find works on the live rows: :errors finds the lost reference only (%s)" % str(listed), listed == ["Chamfer 1"] and tree._query_hint.text.contains("1 match"))
	tree.clear_query()
	table.close()
	await rig.frames(2)
	quit()
