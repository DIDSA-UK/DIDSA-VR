extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + llvmpipe, same recipe as tests/section_render.gd):
##   xvfb-run -a "$GODOT" --path . --script res://tests/hidden_selection_render.gd
## A selected part that is hidden is drawn see-through (scripts/hidden_selection.gd): over a dark and a light panel side by side its middle is tinted the selection's yellow and
## both panels still tell apart through it; the section plane cuts it like a part; let go of, nothing is left. The same for a hidden body on the design table's copy.
## GL-compatibility render, not the project's mobile renderer. DIDSA_SHOTS=<folder> keeps the pictures.

const Rig := preload("res://tests/helpers/table_rig.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")


func shoot(shot: String) -> Image:
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if OS.get_environment("DIDSA_SHOTS") != "":
		img.save_png("%s/%s.png" % [OS.get_environment("DIDSA_SHOTS"), shot])
	return img


func panel(parent: Node, at: Vector3, grey: float) -> void:
	var m := MeshInstance3D.new()
	var q := QuadMesh.new()
	q.size = Vector2(4, 8)
	m.mesh = q
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = Color(grey, grey, grey)
	m.material_override = mat
	parent.add_child(m)
	m.global_position = at


func yellowness(c: Color) -> float:
	return (c.r + c.g) * 0.5 - c.b


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(960, 540))
	var rig = Rig.new()
	await rig.boot(self, false)
	var main = rig.main
	var part := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(1.6, 1.0, 1.0)
	part.mesh = bm
	part.add_to_group("grabbable_parts")
	main.add_child(part)
	part.global_transform = Transform3D(Basis(Vector3.UP, 0.0), Vector3(0, 31.5, -3))
	panel(main, Vector3(-2, 31.5, -6), 0.15)
	panel(main, Vector3(2, 31.5, -6), 0.45)
	var eye := Camera3D.new()
	main.add_child(eye)
	eye.make_current()
	eye.global_position = Vector3(0, 31.5, 0)
	part.visible = false
	var w := 960
	var h := 540
	var bare := await shoot("world_hidden")
	w = bare.get_width()
	h = bare.get_height()
	var l := Vector2i(int(w * 0.45), int(h * 0.52))
	var r := Vector2i(int(w * 0.55), int(h * 0.52))
	rig.r.select_external(part, part.global_position)
	var lit := await shoot("world_hidden_selected")
	print("SMOKE a hidden part, selected, tints what is behind it the selection's yellow: ", yellowness(lit.get_pixelv(l)) > yellowness(bare.get_pixelv(l)) + 0.05 and yellowness(lit.get_pixelv(r)) > yellowness(bare.get_pixelv(r)) + 0.05,
		" ", lit.get_pixelv(l), " ", lit.get_pixelv(r))
	var before := bare.get_pixelv(r).b - bare.get_pixelv(l).b
	var through := lit.get_pixelv(r).b - lit.get_pixelv(l).b # (the yellow has almost no blue: what blue differs is the panels')
	print("SMOKE ...and it is see-through: most of the difference between the two panels still shows: ", through > before * 0.6, " ", through, " of ", before)
	RenderingServer.global_shader_parameter_set("section_plane_origin", Vector3(0, 31.5, -3.0))
	RenderingServer.global_shader_parameter_set("section_plane_normal", Vector3(1, 0, 0)) # keeps x > 0
	RenderingServer.global_shader_parameter_set("section_enabled", true)
	var cut := await shoot("world_section")
	print("SMOKE the section plane cuts it like a part: ", cut.get_pixelv(l).is_equal_approx(bare.get_pixelv(l)) and yellowness(cut.get_pixelv(r)) > yellowness(bare.get_pixelv(r)) + 0.05)
	RenderingServer.global_shader_parameter_set("section_enabled", false)
	part.visible = true
	await shoot("world_shown_selected")
	part.visible = false
	rig.r._clear_selection()
	var gone := await shoot("world_let_go")
	print("SMOKE let go of: nothing is left: ", gone.get_pixelv(l).is_equal_approx(bare.get_pixelv(l)) and gone.get_pixelv(r).is_equal_approx(bare.get_pixelv(r)))

	# --- the design table's copy, from in front of the console
	var maker := BuildTree.base_id(str((rig.box.get_meta("body_ids") as Array)[0]))
	rig.fake.filtered_mesh_bytes = rig.fake.mesh_bytes
	rig.fake.feature_rows = {"PART_BOX": [{"type": "extrude", "id": maker, "sketch_feature_id": "none", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 12.0}]}
	var table = rig.table
	table.seat(rig.box)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await table.build.reload()
	rig.ed.markers.set_markers_visible(false)
	var pivot: Vector3 = table.pivot.global_position
	eye.global_position = pivot + table.global_transform.basis * Vector3(0.18, 0.22, 0.45)
	eye.look_at(pivot, Vector3.UP)
	table.build.select(maker)
	await shoot("table_shown_selected")
	await table.build.toggle_hidden(maker)
	for key in ["body_ids", "face_ids", "topology"]:
		table.table_copy.remove_meta(key)
	table._view_empty = true # (the fake backend sends the whole mesh whatever is hidden: the copy is emptied as it is when nothing is left to show)
	table.apply_view_mode()
	table.build.select("")
	var empty := await shoot("table_hidden")
	table.build.select(maker)
	var ghosted := await shoot("table_hidden_selected")
	var changed := 0
	for y in range(int(h * 0.3), int(h * 0.7), 4):
		for x in range(int(w * 0.3), int(w * 0.7), 4):
			if yellowness(ghosted.get_pixel(x, y)) > yellowness(empty.get_pixel(x, y)) + 0.03:
				changed += 1
	print("SMOKE a hidden body selected on the BUILD tab shows on the table's empty copy: ", changed > 200, " ", changed)
	quit()
