extends "res://tests/table_zoom.gd"
## NEEDS A REAL RENDER (Xvfb). A beam of 6 m on the design table, for a person to look at, and a few pixels of each picture: whole at its fitted size, its end at 15 times
## that, cut off at the table's edges, with the planes' squares, and the same with a 3D sketch open; and what a frame costs with and without the cut.
##   xvfb-run -a godot --path . --script res://tests/table_zoom_render.gd -- <folder>     (default user://shots)

const Shot := Vector2i(1500, 1000)

var _camera: Camera3D
var _port: SubViewport
var _to := "user://shots"


func shot(called: String) -> Image:
	var middle: Vector3 = table.to_global(Vector3(0, 0.17, 0))
	var from := middle + Vector3(-0.35, 0.42, 0.95)
	_camera.global_transform = Transform3D(Basis.looking_at(middle - from, Vector3.UP), from)
	table.poke_render()
	await rig.frames(4)
	await RenderingServer.frame_post_draw
	var image := _port.get_texture().get_image()
	image.save_png(_to.path_join("zoom_%s.png" % called))
	return image


func bright(image: Image, at: Vector3, against: Image) -> float:
	## How much a pixel at a place in the world differs from the same one in another picture.
	var p := Vector2i(_camera.unproject_position(at))
	if not Rect2i(Vector2i.ZERO, image.get_size()).has_point(p):
		return -1.0
	var a := image.get_pixelv(p)
	var b := against.get_pixelv(p)
	return absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b)


func spilled(image: Image) -> int:
	## How many places of a picture show something of the part though they do not look through the box it is cut off at.
	table.table_copy.visible = false
	var without := await shot("without")
	table.table_copy.visible = true
	var box: CutBox = table.sight.slab_box().grown(0.004)
	var n := 0
	var shown := 0
	for x in range(0, Shot.x, 6):
		for y in range(0, Shot.y, 6):
			var a := image.get_pixel(x, y)
			var b := without.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) < 0.03:
				continue
			shown += 1
			var t: Vector2 = box.span(_camera.project_ray_origin(Vector2(x, y)), _camera.project_ray_normal(Vector2(x, y)))
			if t.x > t.y:
				n += 1
	print("spilled: ", n, " of ", shown)
	return n if shown > 200 else -1


func frame_ms() -> Array:
	## What the picture costs: the renderer's own time on the CPU and on the GPU, the middle of 40 frames.
	RenderingServer.viewport_set_measure_render_time(_port.get_viewport_rid(), true)
	var cpu := []
	var gpu := []
	for i in 44:
		await RenderingServer.frame_post_draw
		if i > 3:
			cpu.append(RenderingServer.viewport_get_measured_render_time_cpu(_port.get_viewport_rid()))
			gpu.append(RenderingServer.viewport_get_measured_render_time_gpu(_port.get_viewport_rid()))
	cpu.sort()
	gpu.sort()
	return [snappedf(cpu[20], 0.01), snappedf(gpu[20], 0.01)]


func closer(times: float) -> void:
	## The beam's end in the middle of the view.
	var spot: Vector3 = table.table_copy.transform * (END - Vector3(60, 0, 0))
	var turn := Basis(Vector3.UP, 0.5) * Basis(Vector3.RIGHT, -PI / 2) # (the beam lies as it would on a floor, turned a little)
	table.apply_pose(Vector3(0.05, 0.2, 0) - turn * spot * times, turn, times)
	await rig.frames(4)


func _init() -> void:
	var given := OS.get_cmdline_user_args()
	if not given.is_empty():
		_to = given[0]
	DirAccess.make_dir_recursive_absolute(_to)
	rig = Rig.new()
	await rig.boot(self, false)
	table = rig.table
	ed = rig.ed
	l = rig.main.get_node("XROrigin3D/LeftController")
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d"]
	await ed.load_server_features()
	_port = SubViewport.new()
	_port.size = Shot
	_port.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_port.msaa_3d = Viewport.MSAA_4X
	root.add_child(_port)
	_camera = Camera3D.new()
	_camera.fov = 50.0
	_port.add_child(_camera)
	_port.world_3d = root.world_3d
	_camera.current = true
	await away()
	for p in get_nodes_in_group("grabbable_parts"):
		p.visible = false # (the arena's parts stand in the way)
	var empty := await shot("empty")
	Beam.dress(rig.box)
	table.seat(rig.box)
	await rig.settle(func() -> bool: return ed.state == "pick_plane")
	await away()
	await closer(1.0)
	await shot("fitted")
	say("fitted: not cut", not ed.clip.active)

	await closer(15.0)
	var large := await shot("large")
	var box: CutBox = table.sight.slab_box()
	say("large: the beam's end is drawn", bright(large, world(END + Vector3(0, 0, 40)), empty) > 0.15)
	say("large: nothing of it is drawn beyond the table's edges, nor of the planes' squares", await spilled(large) == 0 and not box.contains(world(END - Vector3(1500, 0, 0))))
	var cut := await frame_ms()
	rig.main.view_modes.set_mode(rig.main.view_modes.Mode.SHADED_EDGES)
	await closer(50.0)
	say("larger, with its edge lines: the same", await spilled(await shot("larger")) == 0)

	# the same with a 3D sketch open
	var ts = ed.sketch3d
	var state := State.from_json({"points": [{"id": "p", "x": 6000.0, "y": 0.0, "z": 0.0}, {"id": "q", "x": 6000.0, "y": 0.0, "z": 160.0}, {"id": "r", "x": 5900.0, "y": 60.0, "z": 160.0}, {"id": "far", "x": 4000.0, "y": 60.0, "z": 160.0}],
		"lines": [{"id": "pq", "a": "p", "b": "q", "construction": false}, {"id": "qr", "a": "q", "b": "r", "construction": false}, {"id": "rf", "a": "r", "b": "far", "construction": false}]})
	rig.fake.sketches_3d["S"] = FakeSketch.new(state)
	rig.fake.feature_rows["PART_BOX"].append({"id": "S", "type": "sketch_3d", "locked": false, "produces": "none"})
	await table.build.reload()
	await ts.reopen("S")
	await closer(15.0)
	var drawn := await shot("sketch3d")
	say("with a 3D sketch open: its line is drawn in view", bright(drawn, world(Vector3(6000, 0, 130)), empty) > 0.15)
	say("...and nothing of it beyond the table's edges", not box.contains(world(Vector3(4500, 60, 160))) and await spilled(drawn) == 0)
	await ts.exit()
	await closer(1.0)
	var whole := await frame_ms()
	print("one picture of 1500 x 1000, [CPU, GPU] ms on this machine's software renderer: whole at its fitted size ", whole, ", large and cut ", cut)
	quit()
