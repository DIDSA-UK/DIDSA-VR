extends SceneTree
## NEEDS A REAL RENDER, not --headless (Xvfb + llvmpipe, same recipe as tests/section_render.gd):
##   xvfb-run -a "$GODOT" --path . --script res://tests/world_sketches_render.gd
## The lines of sketches in the world (scripts/world_sketches.gd): the three choices with several parts, a part lit by its lines, the section plane through them, a
## thumbnail. GL-compatibility render, not the project's mobile renderer. DIDSA_SHOTS=<folder> keeps the pictures.

const Rig := preload("res://tests/helpers/table_rig.gd")
const Glb := preload("res://tests/helpers/sketch_glb.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")


func shoot(shot: String) -> Image:
	for i in 4:
		await process_frame
	await RenderingServer.frame_post_draw
	var img := root.get_viewport().get_texture().get_image()
	if OS.get_environment("DIDSA_SHOTS") != "":
		img.save_png("%s/%s.png" % [OS.get_environment("DIDSA_SHOTS"), shot])
	return img


func differs(a: Image, b: Image, at: Vector2i, around := 3) -> bool:
	## Something else is drawn near that pixel.
	for x in range(-around, around + 1):
		for y in range(-around, around + 1):
			var p := at + Vector2i(x, y)
			var one := a.get_pixelv(p)
			var two := b.get_pixelv(p)
			if absf(one.r - two.r) + absf(one.g - two.g) + absf(one.b - two.b) > 0.2:
				return true
	return false


func _initialize() -> void:
	DisplayServer.window_set_size(Vector2i(1280, 720))
	var rig = Rig.new()
	await rig.boot(self, false)
	var main = rig.main
	rig.table.close()
	var portal := []
	for z in [0, 400, 800]:
		portal.append([Vector3(0, 0, z), Vector3(0, 500, z), Vector3(300, 650, z), Vector3(600, 500, z), Vector3(600, 0, z)])
	for p in [[0, 500], [300, 650], [600, 500]]:
		portal.append([Vector3(p[0], p[1], 0), Vector3(p[0], p[1], 800)])
	var arc := []
	for i in 33:
		arc.append(Vector3(150 + 100 * cos(TAU * i / 32.0), 150 + 100 * sin(TAU * i / 32.0), 0))
	var plate := [[Vector3(0, 0, 0), Vector3(300, 0, 0), Vector3(300, 300, 0), Vector3(0, 300, 0), Vector3(0, 0, 0)], arc]
	var round_box := [[Vector3(-30, -30, 101), Vector3(130, -30, 101), Vector3(130, 130, 101), Vector3(-30, 130, 101), Vector3(-30, -30, 101)]]
	main._show_model(Glb.add(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"),
		{"PART_BOX": [Glb.sketch("b1", round_box)], "PART_PORTAL": [Glb.sketch("p1", portal)], "PART_PLATE": [Glb.sketch("s1", plate, false, false)]},
		{"occ_box": "PART_BOX", "occ_portal": "PART_PORTAL", "occ_plate": "PART_PLATE"},
		[["occ_portal", "Portal", [-800, -100, -300]], ["occ_plate", "Plate", [480, -50, 0]]]), "", 0.001)
	main.assembly_root.position = Vector3(0, 31, -1.6)
	var eye := Camera3D.new()
	main.add_child(eye)
	eye.make_current()
	eye.fov = 50.0
	eye.global_transform = Transform3D(Basis.IDENTITY, Vector3(-0.1, 31.75, 0.1)).looking_at(Vector3(0, 31.15, -1.6))
	var parts := {}
	for p in get_nodes_in_group("grabbable_parts"):
		parts[p.get_meta("occurrence_id")] = p
	var at := func(id: String, local: Vector3) -> Vector2i: return Vector2i(eye.unproject_position(parts[id].global_transform * local))
	var on_portal: Vector2i = at.call("occ_portal", Vector3(0, 250, 800))
	var on_plate: Vector2i = at.call("occ_plate", Vector3(150, 0, 0))
	var on_box: Vector2i = at.call("occ_box", Vector3(130, 90, 101))

	main.view_modes.set_sketch_choice(WorldSketches.Choice.NONE)
	var none := await shoot("sketches_none")
	main.view_modes.set_sketch_choice(WorldSketches.Choice.NO_BODY)
	var some := await shoot("sketches_where_no_body")
	main.view_modes.set_sketch_choice(WorldSketches.Choice.ALL)
	var all := await shoot("sketches_all")
	print("SMOKE where there is no body: the lines of the parts without one are drawn, and only theirs: ", differs(none, some, on_portal) and differs(none, some, on_plate) and not differs(none, some, on_box))
	print("SMOKE all: the solid's too: ", differs(none, all, on_box) and differs(none, all, on_portal))
	main.view_modes.set_sketch_choice(WorldSketches.Choice.NO_BODY)
	rig.r._set_selection(parts["occ_portal"], parts["occ_portal"].global_position)
	var lit := await shoot("sketches_selected")
	var best := -1.0
	for x in range(-3, 4):
		var c := lit.get_pixelv(on_portal + Vector2i(x, 0))
		best = maxf(best, (c.r + c.g) * 0.5 - c.b)
	print("SMOKE selected: its lines are the selection's yellow, the other part's are not: ", best > 0.3 and not differs(some, lit, on_plate), " ", best)
	rig.r._clear_selection()
	RenderingServer.global_shader_parameter_set("section_plane_origin", parts["occ_portal"].global_transform * Vector3(300, 0, 0))
	RenderingServer.global_shader_parameter_set("section_plane_normal", Vector3(1, 0, 0)) # keeps x > 0
	RenderingServer.global_shader_parameter_set("section_enabled", true)
	var cut := await shoot("sketches_section")
	RenderingServer.global_shader_parameter_set("section_enabled", false)
	var kept: Vector2i = at.call("occ_portal", Vector3(600, 250, 800))
	print("SMOKE the section plane cuts them: ", differs(some, cut, on_portal) and not differs(some, cut, kept, 1))
	var picture: Image = await main.room_manager.thumbnails.render_model(main.assembly_root)
	var drawn := 0
	for x in picture.get_width():
		for y in picture.get_height():
			var c := picture.get_pixel(x, y)
			if c.b > c.r + 0.15 and c.b > 0.4:
				drawn += 1
	print("SMOKE a thumbnail shows them: ", drawn > 60, " ", drawn)
	if OS.get_environment("DIDSA_SHOTS") != "":
		picture.save_png("%s/sketches_thumbnail.png" % OS.get_environment("DIDSA_SHOTS"))
	quit()
