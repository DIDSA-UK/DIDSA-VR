extends "res://tests/design_table_fabrication.gd"
## Pictures of a frame on the design table, for a person to look at, and a few pixels of each to check that it is really drawn: the section window, the members with their dots, the
## same frame at true size in the room and a joint opened there, a joint with the small models of its corner, a member with its section to point at, the cut list, and a plane square to a line being placed (Create Plane). The members are plain bars here (the fake backend).
##   xvfb-run -a godot --path . --script res://tests/design_table_fabrication_render.gd -- <folder>     (default user://shots)

const Look := preload("res://scripts/design_table/fabrication/look.gd")
const Shot := Vector2i(1200, 800)

var _camera: Camera3D
var _port: SubViewport
var _to := "user://shots"


func shot(called: String, from: Vector3, to: Vector3, fov := 60.0) -> Image:
	RenderingServer.render_loop_enabled = true # (off while it waits: nobody sees those pictures)
	_camera.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
	_camera.fov = fov
	rig.table.poke_render()
	await rig.frames(5)
	await RenderingServer.frame_post_draw
	var image := _port.get_texture().get_image()
	image.save_png(_to.path_join("fabrication_%s.png" % called))
	RenderingServer.render_loop_enabled = false
	return image


func seen(image: Image, at: Vector3, test: Callable, within := 5) -> bool:
	## Whether a pixel round this place in the world passes the test.
	var mid := Vector2i(_camera.unproject_position(at))
	for x in range(-within, within + 1):
		for y in range(-within, within + 1):
			var p := mid + Vector2i(x, y)
			if Rect2i(Vector2i.ZERO, image.get_size()).has_point(p) and test.call(image.get_pixelv(p)):
				return true
	return false


func _init() -> void:
	var given := OS.get_cmdline_user_args()
	if not given.is_empty():
		_to = given[0]
	DirAccess.make_dir_recursive_absolute(_to)
	RenderingServer.render_loop_enabled = false
	await boot_fake(5.0)
	rig.fake.api_features = ["sketch_3d", "fabrications", "sections", "mesh.changed", "cut_list", "plane.square_to_line"]
	_port = SubViewport.new()
	_port.size = Shot
	_port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_port.msaa_3d = Viewport.MSAA_4X
	root.add_child(_port)
	_camera = Camera3D.new()
	_port.add_child(_camera)
	_port.world_3d = root.world_3d
	_camera.current = true
	var table = rig.table
	var eye: Vector3 = table.global_transform * Vector3(0.0, 0.62, 0.95)
	var mid: Vector3 = table.global_transform * Vector3(0.0, 0.24, 0.0)
	table._camera.global_position = eye
	var yellow := func(c: Color) -> bool: return c.r > c.b + 0.15 and c.g > c.b + 0.1
	var blue := func(c: Color) -> bool: return c.b > c.r + 0.25
	var pale := func(c: Color) -> bool: return minf(c.r, minf(c.g, c.b)) > 0.8

	frame.store = Store.new()
	table.manager.activate("fabrication")
	await opened()
	var w = frame.section_window
	w.set_page("shs_cold")
	w.pick(frame.catalogue.choice(frame.catalogue.family("shs_cold"), frame.catalogue.family("shs_cold")["sizes"][5]))
	table.fit_sketch()
	await create_timer(0.6).timeout # (it moves there, by the clock)
	await rig.frames(6)
	var a := await shot("section", eye, table.global_transform * Vector3(0.0, 0.35, 0.0), 70.0)
	say("the section window stands over the table", seen(a, w.global_position, func(c: Color) -> bool: return c.get_luminance() < 0.25))
	w.use()
	for line in ["ab", "bc", "cd"]:
		await pull_line(line)
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 3)
	table.fit_sketch()
	await create_timer(0.6).timeout # (it moves there, by the clock)
	await rig.frames(6)
	var f := await shot("frame", eye, mid)
	say("the members are drawn", seen(f, world(on_line("bc", 0.3)), yellow) and seen(f, world(on_line("cd", 0.6)), yellow))
	say("a dot is seen on a joint, though it is inside the members", seen(f, world(points["b"]), pale, 3))

	# The room: the same frame at true size beside the table, and the table with it.
	for p in get_nodes_in_group("grabbable_parts"):
		p.visible = p == rig.box
	rig.box.global_position = table.global_position + Vector3(0.75, -0.4, -0.5)
	await rig.frames(4)
	var there := func(mm: Array) -> Vector3: return rig.box.global_transform * Vector3(mm[0], mm[1], mm[2])
	var back: Vector3 = table.global_position + Vector3(0.35, 0.75, 1.3)
	var r := await shot("room", back, table.global_position + Vector3(0.5, 0.0, 0.0), 75.0)
	say("the frame is seen in the room, too, and on the table as before", seen(r, there.call(on_line("bc", 0.3)), yellow) and seen(r, there.call(on_line("cd", 0.6)), yellow) and seen(r, world(on_line("bc", 0.3)), yellow))
	say("...with a dot on its joint", seen(r, there.call(points["b"]), pale, 4))
	var at: Vector3 = there.call(points["b"])
	table._camera.global_position = at + Vector3(-0.1, 0.35, 1.2)
	await rig.aim(at + Vector3(0.2, 0.3, 0.9), at)
	await rig.pull()
	await rig.settle(func() -> bool: return frame.models.plates.size() == 3)
	await rig.frames(4)
	var o := await shot("room_joint", table._camera.global_position, at + Vector3(0.0, -0.05, 0.0), 75.0)
	say("a joint that is opened there has its small models before the eyes", frame._row_at != null and seen(o, frame.models.plates[0]["model"].global_position, func(c: Color) -> bool: return yellow.call(c) or blue.call(c), 20))
	say("...and is seen over them", seen(o, at, blue, 3) and range(3).all(func(i: int) -> bool: return _camera.unproject_position(at).y < _camera.unproject_position(frame.models.plates[i]["node"].global_transform * Vector3(0.0, Look.CORNER_SIZE * 0.5, 0.0)).y))
	await b()
	table._camera.global_position = eye

	await laser_to(points["b"])
	await rig.pull()
	await rig.settle(func() -> bool: return frame.models.plates.size() == 3)
	await rig.frames(4)
	var j := await shot("joint", eye, mid)
	say("the small models stand on their plates", seen(j, frame.models.plates[0]["model"].global_position, func(c: Color) -> bool: return yellow.call(c) or blue.call(c), 20))
	say("the plate of how it is made now is lit", seen(j, frame.models.plates[0]["node"].global_transform * Vector3(-0.06, -0.075, -Look.CORNER_SIZE * 0.5), blue))
	await b()

	await pull_line("bc", 0.5)
	await option("member_place")
	await rig.frames(6)
	var m := await shot("member", eye, table.global_transform * Vector3(0.0, 0.35, 0.0), 70.0)
	say("the member in hand is lit, the others are not", seen(m, world(on_line("bc", 0.3)), blue) and seen(m, world(on_line("cd", 0.6)), yellow))
	await b()
	await b()
	await option("frame_cut_list")
	await rig.settle(func() -> bool: return frame.cut_list.list != null)
	frame.cut_list.choose(1)
	await shot("cut_list", table.global_transform * Vector3(-0.35, 0.60, 1.05), table.global_transform * Vector3(-0.4, 0.22, 0.0), 65.0)
	await option("apply")
	say("closed again", await shut() and frame.view == null)

	frame.cut_list.close()
	table.manager.activate("create_plane")
	await rig.ed.on_option("pl_m_line")
	await rig.frames(4)
	await laser_to(on_line("bc", 0.6))
	await rig.pull()
	rig.ed.on_option_slid("pl_slide", 0.3)
	table.fit_sketch()
	await create_timer(0.6).timeout
	var s := await shot("square_plane", table.global_transform * Vector3(-0.35, 0.62, 0.95), mid)
	say("the plane that is being placed is seen on its line", seen(s, rig.ed.markers._new.global_position, yellow, 12))
	RenderingServer.render_loop_enabled = true
	quit()
