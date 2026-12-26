extends "res://tests/design_table_sketch3d.gd"
## Pictures of a 3D sketch on the design table, for a person to look at, and a few pixels of each to check that the lines are really drawn (their shader only runs
## with a renderer): drawing, a plane, Select with a size open, the closed sketch on the part, a Pull before it
## is made, a sketch on the part's corners and on a picked face. Under Xvfb:
##   xvfb-run -a godot --path . --script res://tests/design_table_sketch3d_render.gd -- <folder>     (default user://shots)

const Shot := Vector2i(1500, 1000)

var _camera: Camera3D
var _port: SubViewport
var _to := "user://shots"


func shot(called: String, from: Vector3, to: Vector3, fov := 50.0) -> Image:
	table_deck().save_png(_to.path_join("sketch3d_deck_%s.png" % called))
	_camera.global_transform = Transform3D(Basis.looking_at(to - from, Vector3.UP), from)
	_camera.fov = fov
	rig.table.poke_render()
	await rig.frames(4)
	await RenderingServer.frame_post_draw
	var image := _port.get_texture().get_image()
	image.save_png(_to.path_join("sketch3d_%s.png" % called))
	return image


func table_deck() -> Image:
	return rig.table._viewport.get_texture().get_image()


func near(image: Image, mm: Variant, colour: Color, within := 4) -> bool:
	## Whether something of about this colour is seen at a place of the sketch.
	var at := Vector2i(_camera.unproject_position(world(mm)))
	for x in range(-within, within + 1):
		for y in range(-within, within + 1):
			var p := at + Vector2i(x, y)
			if Rect2i(Vector2i.ZERO, image.get_size()).has_point(p):
				var c := image.get_pixelv(p)
				if absf(c.r - colour.r) + absf(c.g - colour.g) + absf(c.b - colour.b) < 0.45:
					return true
	return false


func _init() -> void:
	var given := OS.get_cmdline_user_args()
	if not given.is_empty():
		_to = given[0]
	DirAccess.make_dir_recursive_absolute(_to)
	rig = Rig.new()
	await rig.boot(self)
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d"]
	ts = rig.ed.sketch3d
	var table = rig.table
	table.ui.select_category("sketch")
	_port = SubViewport.new()
	_port.size = Shot
	_port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_port.msaa_3d = Viewport.MSAA_4X
	root.add_child(_port)
	_camera = Camera3D.new()
	_port.add_child(_camera)
	_port.world_3d = root.world_3d
	_camera.current = true
	await rig.ed.load_server_features()
	var pivot: Vector3 = table.pivot.global_position
	var eye := pivot + Vector3(-0.12, 0.28, 0.75)
	table._camera.global_position = eye

	# Drawing with the tip: a leg and half a beam, and the next line
	await ts.start()
	await tip_to([0, 0, 0])
	await pull()
	await tip_to([0, 80, 0])
	await type("160")
	await pull()
	await tip_to([40, 160, 0])
	await type("120")
	await pull()
	await tip_to([122, 162, 60])
	await type("90")
	await tip_to([122, 162, 60])
	var a := await shot("draw", eye, pivot + Vector3(0.05, 0.0, 0))
	say("a line along X is drawn in X's colour", near(a, [40, 160, 0], Color(1, 0.35, 0.35)))
	say("a line along Y in Y's, also where the part is before it", near(a, [0, 130, 0], Color(0.65, 0.95, 0.7)))
	await shot("console", pivot + Vector3(0.0, 0.42, 1.0), pivot + Vector3(0, -0.28, 0.1), 62.0)
	await pull()

	# On a plane, with a sloping line and the tip off the plane
	await pad("XY" if ts.session.drawing.plane != null else "plane")
	await pad("XY")
	await tip_to([200, 120, 125])
	await shot("plane", eye, pivot + Vector3(0.05, 0.0, 0))
	await pad("axes")
	await pad("exit")
	await rig.frames(4)
	await laser_to([300, 300, 300], 0.2)
	var c := await shot("closed", eye, pivot + Vector3(0.05, 0.0, 0))
	say("closed, it is drawn on the part", near(c, [40, 160, 0], Color(0.31, 0.77, 1.0)))

	# Select, with a size open
	await ts.reopen(rig.table.build.features[0]["id"])
	await pad("select")
	await laser_to([80, 160, 0])
	await pull()
	await type("14")
	await laser_to([0, 60, 0])
	var s := await shot("select", eye, pivot + Vector3(0.05, 0.0, 0))
	say("what is selected is lit", near(s, [80, 160, 0], Color(1.0, 0.8, 0.4), 9))
	await shot("select_console", pivot + Vector3(0.25, 0.42, 1.05), pivot + Vector3(0.18, -0.2, 0.1), 66.0)
	await copies(eye, pivot)
	await on_the_part(eye, pivot)
	quit()


func copies(eye: Vector3, pivot: Vector3) -> void:
	## A portal pulled twice, before the trigger; then a box frame's numbers.
	ts.choosing.cancel_size()
	ts.choosing.clear()
	for l in state().lines:
		ts.choosing.choose(l["id"])
	await pad("tool:1")
	var from: PackedFloat64Array = ts.session.drawing.base()
	await tip_to([from[0], from[1], from[2] - 60])
	await pad("z")
	await tip_to([from[0], from[1], from[2] - 61])
	await type("70")
	await pad("box:1")
	await type("2")
	await tip_to([from[0], from[1], from[2] - 61])
	var p := await shot("pull", pivot + Vector3(-0.62, 0.5, 0.45), pivot + Vector3(0.0, 0.06, -0.1))
	var to: PackedFloat64Array = ts.session.look().preview.lines[0][0]
	say("a pull is seen before it is made", near(p, to, Color.WHITE, 12) or near(p, G.v(to[0], to[1], to[2]), Color(0.65, 0.95, 0.7), 12))
	await pull()
	await pad("exit")
	await rig.frames(4)


func on_the_part(eye: Vector3, pivot: Vector3) -> void:
	## A new sketch that starts at the part's corners, with the hand on the next one; and a face picked to draw on.
	rig.fake.feature_rows["PART_BOX"].clear()
	rig.fake.sketches_3d.clear()
	await rig.table.build.reload()
	await ts.start()
	for sketch in rig.fake.sketches_3d.values():
		for q in ts.session.shapes.points:
			sketch._part[FakeSketch._key(q["ref"])] = [q["at"]]
		for f in ts.session.shapes.faces:
			sketch.know_plane({"face_ref": f["ref"]}, f["at"], f["normal"])
	await laser_to([0, 0, 100])
	await pull()
	await tip_to([0, 150, 100])
	await pull()
	await tip_to([100, 150, 100])
	await pull()
	await tip_to([101, 101, 101])
	var c := await shot("part", eye, pivot + Vector3(0.05, 0.0, 0))
	say("the corner that is caught has a ring", near(c, [100, 100, 100], Color(0.45, 1.0, 0.6), 14))
	await pull()
	await b()
	await pad("plane")
	await pad("pick")
	rig.ed.markers.set_fixed_hidden(true)
	await tip_to([40, 40, 101])
	await shot("pick", eye, pivot + Vector3(0.05, 0.0, 0))
	await pull()
	await laser_to([20, 30, 100])
	await pull()
	await tip_to([70, 60, 101])
	await shot("face", eye, pivot + Vector3(0.05, 0.0, 0))
	await b()
