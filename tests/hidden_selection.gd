extends SceneTree
## What is selected AND hidden is drawn see-through, in the selection's own look: in the world (scripts/hidden_selection.gd: a part that stays selected after Hide, a hidden part
## or sub-assembly selected from its tree row) and on the design table (scripts/design_table/table_ghost.gd: a hidden body, sketch, made plane, or a switched-off item of the
## Origin folder, selected on the BUILD tab). Never for what is hidden because it is shown elsewhere, never pickable, gone when shown or let go of. Fake backend.
## Run: "$GODOT" --headless --path . --script res://tests/hidden_selection.gd  (see tests/README.md); the look is tests/hidden_selection_render.gd

const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const Rig := preload("res://tests/helpers/table_rig.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")


func row_line(table, prefix: String) -> HBoxContainer:
	for line in table.tree.visible_lines():
		var nb: Button = line.get_child(2)
		if nb.visible and nb.text.begins_with(prefix):
			return line
	return null


func kinds(table) -> Array:
	var out: Array = table.ghost.nodes().map(func(n) -> String: return "faces" if n.material_override == table.ghost._face_material else "lines") # (not by name: one drawn while the last is still being freed is renamed)
	out.sort()
	return out


func colliders(node: Node) -> int:
	return node.find_children("*", "CollisionObject3D", true, false).size()


func _initialize() -> void:
	var rig = Rig.new()
	await rig.boot(self, false)
	var main = rig.main
	var table = rig.table
	var fake = rig.fake
	var ghosts = main.hidden_selection
	var box: MeshInstance3D = rig.box
	var cyl: MeshInstance3D = null
	for p in get_nodes_in_group("grabbable_parts"):
		if p.get_meta("occurrence_id", "") == "occ_cyl":
			cyl = p

	# --- the world
	main.select_tree_members(["occ_box"], [box], "Box")
	await rig.frames(2)
	print("SMOKE a selected part that is shown has no stand-in: ", ghosts.count() == 0)
	main.set_tree_members_visible([box], false, "Box")
	await rig.frames(2)
	var ghost: MeshInstance3D = ghosts.ghost_of(box)
	print("SMOKE hidden while selected: it stays selected, stays hidden, and a stand-in is drawn in its place: ", rig.r.selected_node == box and not box.visible and ghost != null and ghost.is_visible_in_tree() and ghost.mesh == box.mesh and ghost.global_transform.is_equal_approx(box.global_transform))
	await create_timer(1.1).timeout # (a selection made from the tree flashes for 0.9 s)
	await rig.frames(2)
	var colour: Color = (ghost.material_override as ShaderMaterial).get_shader_parameter("colour")
	var overlay: Color = rig.r.selection_colour()
	print("SMOKE ...in the selection's colour and more see-through than it: ", is_equal_approx(colour.r, overlay.r) and is_equal_approx(colour.g, overlay.g) and is_equal_approx(colour.b, overlay.b) and colour.a > 0.05 and colour.a < overlay.a)
	print("SMOKE ...with its CAD edges, and nothing a laser or a grip could meet: ", ghost.get_node_or_null("Edges") != null and colliders(ghosts) == 0 and not ghost.is_in_group("grabbable_parts"))
	box.global_position += Vector3(0.2, 0.0, 0.0)
	await rig.frames(2)
	print("SMOKE the stand-in follows the part's pose: ", ghosts.ghost_of(box).global_transform.is_equal_approx(box.global_transform))
	main.set_tree_members_visible([box], true, "Box")
	await rig.frames(2)
	print("SMOKE shown again: the stand-in goes: ", ghosts.count() == 0)
	main.clear_tree_selection()
	main.set_tree_members_visible([box], false, "Box")
	await rig.frames(2)
	print("SMOKE hidden and not selected: nothing is drawn: ", ghosts.count() == 0)
	var picked: Dictionary = main.select_tree_members(["occ_box"], [box], "Box")
	await rig.frames(2)
	print("SMOKE a hidden part selected from its row is drawn see-through, still hidden: ", picked["kind"] == "part" and ghosts.ghost_of(box) != null and not box.visible)
	main.select_tree_members(["occ_box"], [box], "Box")
	await rig.frames(2)
	print("SMOKE ...the row pressed again lets go of it, and it is gone: ", ghosts.count() == 0)
	main.select_tree_members([], [box, cyl], "Assembly")
	await rig.frames(2)
	print("SMOKE a sub-assembly selected with one part hidden: only the hidden one has a stand-in: ", ghosts.count() == 1 and ghosts.ghost_of(box) != null)
	cyl.visible = false
	await rig.frames(2)
	print("SMOKE ...and both once both are hidden: ", ghosts.count() == 2)
	main.clear_tree_selection()
	cyl.visible = true
	box.visible = true
	await rig.frames(2)

	# --- on the table: hidden because the table shows it
	var body := str((box.get_meta("body_ids") as Array)[0])
	var maker := BuildTree.base_id(body)
	fake.filtered_mesh_bytes = fake.mesh_bytes
	fake.feature_rows = {"PART_BOX": [
		{"type": "sketch", "id": "sk_a", "sketch_id": "sA", "plane_feature_id": null},
		{"type": "extrude", "id": maker, "sketch_feature_id": "sk_a", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 12.0},
		{"type": "create_plane", "id": "pl_a", "plane_type": "offset_face", "offset": 5.0, "face_refs": [], "origin": [0, 0, 30], "normal": [0, 0, 1], "x_axis": [1, 0, 0], "y_axis": [0, 1, 0]},
	]}
	table.seat(box)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	main.visibility_ruled_parts.clear()
	await table.build.reload()
	main.select_tree_members(["occ_box"], [box], "Box")
	await rig.frames(3)
	print("SMOKE the part on the table is hidden in the world because the table shows it: no stand-in: ", not box.visible and ghosts.count() == 0)
	main.clear_tree_selection()

	# --- the BUILD tab: a body
	table.tree.show_tab("build")
	await rig.frames(3)
	row_line(table, "Extrude 1").get_child(2).pressed.emit()
	await rig.frames(3)
	print("SMOKE a shown feature selected: lit as always, nothing see-through: ", rig.ed.highlight.set_nodes().size() > 0 and table.ghost.nodes().is_empty())
	await table.build.toggle_hidden(maker)
	await rig.frames(4)
	print("SMOKE hidden while selected: its body is drawn see-through on the copy, faces and edges, and it stays selected: ", table.build.selected_id == maker and kinds(table) == ["faces", "lines"] and table.ghost.nodes().all(func(n): return n.get_parent() == table.table_copy and n.is_visible_in_tree()), " ", kinds(table))
	var faces: MeshInstance3D = table.ghost.nodes().filter(func(n): return n.material_override == table.ghost._face_material)[0]
	print("SMOKE ...the body's own shape in its own place: ", faces.get_aabb().is_equal_approx(HiddenBodies.box_of(box)))
	print("SMOKE ...fainter than the lit faces: ", (faces.material_override as ShaderMaterial).get_shader_parameter("colour").a < 0.3)
	await table.build.toggle_hidden(maker)
	await rig.frames(4)
	print("SMOKE shown again: the see-through one goes and the body is lit again (it is still selected): ", table.ghost.nodes().is_empty() and rig.ed.highlight.set_nodes().size() > 0)
	await table.build.toggle_hidden(maker)
	table.build.select("")
	await rig.frames(4)
	print("SMOKE hidden and not selected: nothing is drawn: ", table.ghost.nodes().is_empty())
	row_line(table, "Extrude 1").get_child(2).pressed.emit()
	await rig.frames(4)
	print("SMOKE a hidden feature selected from its row is drawn see-through: ", kinds(table) == ["faces", "lines"])
	rig.ed.clear_part_selection()
	await rig.frames(3)
	print("SMOKE ...and let go of (the drawer's X, a pull on empty space) it goes: ", table.ghost.nodes().is_empty())
	table.build.select_body(body)
	await rig.frames(3)
	print("SMOKE a hidden body selected by its own id is drawn too: ", kinds(table) == ["faces", "lines"])
	# --- rolled back: the see-through body is the rolled-back one, not the finished one
	table.build.rollback_to = maker
	fake.mesh_ok = false
	table.build.select(maker)
	await rig.frames(2)
	print("SMOKE the rolled-back part could not be read: it says so: ", table.status().begins_with("Couldn't show the hidden body"), " ", table.status())
	fake.mesh_ok = true
	fake.calls.clear()
	table.build.select("")
	await rig.ed.refresh_view()
	table.build.select(maker)
	await rig.frames(4)
	var asked: Array = fake.calls.filter(func(c): return str(c[0]).contains("rollback_excluded_feature_ids=pl_a") and not str(c[0]).contains("hidden_feature_ids"))
	print("SMOKE rolled back: the hidden body is read as it is then, once, with nothing left out: ", asked.size() == 1, " ", asked.size())
	var drawn_from: Dictionary = table.ghost._source()
	print("SMOKE ...and drawn from that, not from the finished part: ", kinds(table) == ["faces", "lines"] and drawn_from["mesh"] != table.seated.mesh and table.ghost._signature.contains(str(drawn_from["mesh"].get_instance_id())))
	table.build.rollback_to = ""
	await rig.ed.refresh_view()
	await rig.frames(4)
	print("SMOKE ...rolled forward: the finished body again: ", kinds(table) == ["faces", "lines"] and table.ghost._source()["mesh"] == HiddenBodies.whole_of(table.seated)["mesh"])
	# --- a tool is open: Hide / Show must not light the selected row's faces among its picks
	await table.build.toggle_hidden(maker)
	table.build.select(maker)
	await rig.frames(2)
	print("SMOKE the shown feature is lit: ", rig.ed.highlight.set_nodes().size() > 0)
	rig.ed.state = "pick_edges"
	await rig.ed.refresh_view()
	await rig.frames(2)
	print("SMOKE ...the picture replaced with a tool open: its faces are not lit again as if picked: ", rig.ed.highlight.set_nodes().is_empty())
	rig.ed.state = "pick_plane"
	table.active_tool = "split" # (it picks its plane in the resting state)
	await rig.ed.refresh_view()
	print("SMOKE ...nor with a tool that picks in the resting state: ", rig.ed.highlight.set_nodes().is_empty())
	table.active_tool = ""
	table.build.relight()
	print("SMOKE ...with no tool it is lit again: ", rig.ed.highlight.set_nodes().size() > 0)
	await table.build.toggle_hidden(maker)
	# --- the fix flow ends: the row that was selected is lit again
	await table.build.toggle_hidden(maker)
	table.build.select(maker)
	rig.ed.fixing = {"state_before": "pick_plane"}
	rig.ed.state = "pick_edges"
	await rig.ed._end_fix("")
	await rig.frames(2)
	print("SMOKE the fix flow left: the selected row's faces are lit again: ", rig.ed.highlight.set_nodes().size() > 0)
	await table.build.toggle_hidden(maker)
	# a made plane
	await table.build.toggle_hidden("pl_a")
	rig.ed.markers.set_markers_visible(false)
	table.build.select("pl_a")
	await rig.frames(3)
	var quad: Node3D = rig.ed.markers._quads["plane:pl_a"]
	print("SMOKE a hidden made plane selected: its square is drawn, in the selection's orange, and cannot be pointed at: ", quad.is_visible_in_tree() and not rig.ed.markers.shows("plane:pl_a") and rig.ed.markers._materials["plane:pl_a"].albedo_color.is_equal_approx(rig.ed.markers.GHOST_COLOUR), " ", table.ghost.nodes().is_empty())
	table.build.select("")
	await rig.frames(3)
	print("SMOKE ...and it goes with the selection: ", not quad.is_visible_in_tree())
	# a sketch
	await rig.ed.sync_rest_sketches()
	var sketches = rig.ed.rest_sketches
	sketches.curves = [{"kind": "curve", "sketch_feature_id": "sk_a", "sketch_id": "sA", "entity_type": "line", "entity_id": "l1", "points": PackedVector3Array([Vector3.ZERO, Vector3(10, 0, 0)]), "key": "curve:sA:l1", "construction": false}]
	table.build.select("sk_a")
	await rig.frames(3)
	print("SMOKE a hidden sketch selected (an extrude used it): its curves are drawn: ", table.build.is_hidden("sk_a") and kinds(table) == ["lines"])
	# the Origin folder
	table.build.visibility.set_on("reference_planes", false)
	table.build.visibility.set_on("origin_axes", false)
	table.tree._build_open["#origin"] = true
	table.tree._rebuild_rows()
	await rig.frames(3)
	rig.ed.set_part_selection([{"kind": "body", "body_id": body, "key": "body:" + body}])
	await rig.frames(2)
	var had: int = rig.ed.part_selection.size()
	row_line(table, "XY plane").get_child(2).pressed.emit()
	await rig.frames(3)
	var m = rig.ed.markers
	print("SMOKE a switched-off reference plane selected from its row: that one square only: ", m._quads["XY"].is_visible_in_tree() and not m._quads["XZ"].is_visible_in_tree() and not m.shows("XY") and table.ghost.nodes().is_empty())
	print("SMOKE ...and what was selected on the part is let go of, not only unlit: ", had == 1 and rig.ed.part_selection.is_empty())
	row_line(table, "X axis").get_child(2).pressed.emit()
	await rig.frames(3)
	var axes = rig.ed.origin_axes
	print("SMOKE a switched-off axis selected: that axis only, and it cannot be pointed at: ", not m.visible and axes._meshes["x"].is_visible_in_tree() and not axes._meshes["y"].is_visible_in_tree() and not axes._meshes["origin"].is_visible_in_tree()
		and axes.pick(Vector3(20, 0, 50), Vector3(0, 0, -1)).is_empty())
	print("SMOKE ...its row stays the selected one: ", (row_line(table, "X axis").get_child(2) as Button).button_pressed)
	table.build.visibility.set_on("origin_axes", true)
	await rig.frames(3)
	print("SMOKE ...switched on, all of them are drawn in their own colours: ", axes._meshes["y"].is_visible_in_tree() and axes._materials["x"].albedo_color.is_equal_approx(axes.COLOURS["X"]))
	table.build.select(maker)
	await rig.frames(3)
	table.close()
	await rig.frames(3)
	print("SMOKE the table closed: nothing is left: ", table.ghost.nodes().is_empty())
	quit()
