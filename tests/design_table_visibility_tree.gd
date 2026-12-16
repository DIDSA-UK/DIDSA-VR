extends SceneTree
## Eyes in the Build tree (plan step 4, table_tree_window.gd; C8: on the shared list): every feature row has an eye that hides or shows the feature in one
## tap WITHOUT selecting it; a hidden row shows the closed eye; the folders (Origin, always, then Bodies, Planes, Surfaces, Curves: only the ones the part has) carry
## one eye each that acts on the whole kind exactly like the drawer's tile (all visible -> hide all, otherwise show all), and the part's own row offers the
## Sketches' Hide / Show in the bar (sketches are features in build order, not a folder); the list itself stays in build order. Fake backend.
## Run: "$GODOT" --headless --path . --script res://tests/design_table_visibility_tree.gd  (see tests/README.md)

const Rig := preload("res://tests/helpers/table_rig.gd")
const Vis := preload("res://scripts/design_table/visibility.gd")
const UiIcons := preload("res://scripts/ui/ui_icons.gd")


func line_of(table, prefix: String) -> HBoxContainer:
	for line in table.tree.visible_lines():
		var nb: Button = line.get_child(2)
		if nb.visible and nb.text.begins_with(prefix):
			return line
	return null


func eye_of(table, prefix: String) -> Button:
	var line := line_of(table, prefix)
	return null if line == null else line.get_child(5)


func bar_button(table, text: String) -> Button:
	for b in table.tree._bar_buttons.get_children():
		if (b as Button).text == text:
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
		{"type": "sketch", "id": "sk_b", "sketch_id": "sB", "plane_feature_id": null},
		{"type": "sketch", "id": "sk_c", "sketch_id": "sC", "plane_feature_id": null},
	]}
	rig.main.visibility_ruled_parts.clear()
	await table.build.reload()
	table.tree.show_tab("build")
	await rig.frames(3)
	var rows: Array = table.tree.visible_lines().filter(func(l): return str(l.get_meta("desc", {}).get("srow", {}).get("key", "")).begins_with("#feature:"))
	print("SMOKE every feature row has an eye on its line (four rows, four eyes): ", rows.size() == 4 and rows.all(func(l): return (l.get_child(5) as Button).visible))
	print("SMOKE the rows stay in build order: ", rows.map(func(l): return (l.get_child(2) as Button).text.split(" ")[0] + (l.get_child(2) as Button).text.split(" ")[1]) == ["Sketch1", "Extrude1", "Sketch2", "Sketch3"])
	print("SMOKE after the load rule the consumed sketch's eye is closed, a free sketch's open: ", eye_of(table, "Sketch 1").icon != eye_of(table, "Sketch 2").icon and table.build.is_hidden("sk_a") and not table.build.is_hidden("sk_b"))
	eye_of(table, "Sketch 2").pressed.emit()
	await rig.frames(4)
	print("SMOKE one tap on a row's eye hides that feature without selecting it: ", table.build.is_hidden("sk_b") and table.build.selected_id == "")
	print("SMOKE ...and its row now shows the closed eye and 'hidden': ", eye_of(table, "Sketch 2").icon == eye_of(table, "Sketch 1").icon and (line_of(table, "Sketch 2").get_child(2) as Button).text.contains("hidden"))
	eye_of(table, "Sketch 2").pressed.emit()
	await rig.frames(4)
	print("SMOKE a second tap shows it again: ", not table.build.is_hidden("sk_b"))

	# the folders (X11, vectors v4): Origin (the three default planes) is always there; Planes only when the part has plane features; Bodies only when the part has a body
	var kinds: Array = table.tree._build_srows.map(func(r): return r["kind"])
	print("SMOKE the folders are Origin (always) and only the kinds the part has (no Planes without a plane feature): ", kinds.has("origin_folder") and not kinds.has("planes_folder") and not kinds.has("surfaces_folder") and not kinds.has("curves_folder"), " ", kinds)
	# Sketches: the part's own row offers their Hide / Show in the bar, by the drawer's rule
	var part_row_name := str(table.build.part_name())
	var root_line := line_of(table, part_row_name)
	root_line.get_child(2).pressed.emit()
	await rig.frames(3)
	var show_sketches := bar_button(table, "Show sketches")
	print("SMOKE the part's own row offers the Sketches (one hidden, the rest shown: Show sketches): ", show_sketches != null and table.build.category_state(Vis.SKETCHES)["state"] == "some")
	show_sketches.pressed.emit()
	await rig.frames(4)
	print("SMOKE a button on a mixed kind shows ALL of it (the drawer's rule): ", table.build.category_state(Vis.SKETCHES)["state"] == "all")
	bar_button(table, "Hide sketches").pressed.emit()
	await rig.frames(4)
	print("SMOKE ...pressed again it hides all of the kind, and the rows' eyes follow: ", table.build.category_state(Vis.SKETCHES)["state"] == "none" and eye_of(table, "Sketch 3").icon == eye_of(table, "Sketch 1").icon)
	print("SMOKE the Build tree and the drawer agree: the drawer's Sketches tile reads the same: ", table.visibility_window.row_state(Vis.SKETCHES)["state"] == "none")
	# the Origin folder's eye: the three reference planes (hidden to start with) show together
	var planes_eye := eye_of(table, "Origin")
	print("SMOKE the Origin folder's eye reads closed to start with (the reference planes are off): ", planes_eye != null and planes_eye.icon == eye_of(table, "Sketch 1").icon)
	planes_eye.pressed.emit()
	await rig.frames(4)
	print("SMOKE ...one tap shows the reference planes (the drawer's one switch) and, v7, the origin point and axes (the other), and the folder reads open: ", table.build.visibility.is_on(Vis.REFERENCE_PLANES) and table.build.visibility.is_on(Vis.ORIGIN_AXES) and eye_of(table, "Origin").icon == eye_of(table, "Extrude 1").icon)
	# tree contract 7: the Origin folder also lists the origin point and the three axes; their eyes are the drawer's "Origin, axes" switch, the planes' the "Ref. planes" one
	table.build.visibility.set_on(Vis.ORIGIN_AXES, false) # (the drawer's Origin, axes tile)
	await rig.frames(3)
	print("SMOKE the folder (planes on, point and axes off) reads half open: ", eye_of(table, "Origin").icon == UiIcons.texture("eye_half", 28) and not table.build.visibility.is_on(Vis.ORIGIN_AXES))
	table.tree._build_open["#origin"] = true
	table.tree._rebuild_rows()
	await rig.frames(3)
	var axis_eye := eye_of(table, "X axis")
	print("SMOKE the open Origin folder lists the point, the axes and the planes, each with an eye (the axes' closed: the switch is off, the planes' open): ", axis_eye != null and eye_of(table, "Origin point") != null and eye_of(table, "XY plane") != null
		and axis_eye.icon == eye_of(table, "Sketch 1").icon and eye_of(table, "XY plane").icon == eye_of(table, "Extrude 1").icon)
	axis_eye.pressed.emit()
	await rig.frames(4)
	print("SMOKE ...one tap on an axis's eye turns the drawer's Origin, axes switch on, for the point and the three axes together, and the planes stay as they were: ", table.build.visibility.is_on(Vis.ORIGIN_AXES) and table.build.visibility.is_on(Vis.REFERENCE_PLANES)
		and eye_of(table, "Y axis").icon == eye_of(table, "Extrude 1").icon and eye_of(table, "Origin point").icon == eye_of(table, "Extrude 1").icon and eye_of(table, "Origin").icon == eye_of(table, "Extrude 1").icon)
	eye_of(table, "XY plane").pressed.emit()
	await rig.frames(4)
	print("SMOKE ...a plane's eye switches only the planes: ", not table.build.visibility.is_on(Vis.REFERENCE_PLANES) and table.build.visibility.is_on(Vis.ORIGIN_AXES) and eye_of(table, "Origin").icon == UiIcons.texture("eye_half", 28))
	eye_of(table, "Origin").pressed.emit()
	await rig.frames(4)
	print("SMOKE ...the folder's eye on a half-open Origin shows all seven, a second tap hides all seven: ", table.build.visibility.is_on(Vis.REFERENCE_PLANES) and table.build.visibility.is_on(Vis.ORIGIN_AXES))
	eye_of(table, "Origin").pressed.emit()
	await rig.frames(4)
	print("SMOKE ...hidden again: ", not table.build.visibility.is_on(Vis.REFERENCE_PLANES) and not table.build.visibility.is_on(Vis.ORIGIN_AXES))
	table.close()
	await rig.frames(2)
	quit()
