extends "res://tests/design_table_sketch3d.gd"
## A part that leaves the design table before the table is done with it: before its features are read, with a sketch open, or while its new shape is on its way. It is not
## lost, the world gets the shape it has now, and the next part on the table does not. Fake backend; with the real one: tests/e2e_table_left_at_once.gd.
## godot --headless --path . --script res://tests/table_left_at_once.gd

const Glb := preload("res://tests/helpers/sketch_glb.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const DirtyMates := preload("res://scripts/design_table/dirty_mates.gd")
const FIXTURE := "res://tests/fixtures/topology_box_cylinder.glb"

var cylinder: MeshInstance3D


func part_of(node: int, part_id: String) -> PackedByteArray:
	## One of the two bodies of the fixture as the whole of the part.
	return Glb.only(FileAccess.get_file_as_bytes(FIXTURE), node, part_id)


func shape(node: MeshInstance3D) -> Vector3:
	return node.mesh.get_aabb().size


func ready_on_table(part_id: String) -> void:
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and rig.table.build.loaded_part == part_id)


func _init() -> void:
	rig = Rig.new()
	await rig.boot(self)
	ts = rig.ed.sketch3d
	for p in get_nodes_in_group("grabbable_parts"):
		if p.get_meta("occurrence_id", "") == "occ_cyl":
			cylinder = p
	rig.fake.occurrences[rig.owner_id].append({"id": "occ_new", "resolved_part_id": "PART_NEW"})
	rig.fake.feature_rows["PART_CYL"] = []
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d", "glb.sketches"]
	await rig.ed.load_server_features()
	await not_read_yet()
	await no_axis_yet()
	await sketch_open()
	await only_looked_at()
	await shape_on_its_way()
	quit()


func blank_part() -> MeshInstance3D:
	return rig.main.add_blank_part(rig.owner_id, "occ_new", Transform3D.IDENTITY)


func not_read_yet() -> void:
	## A part with only points or construction lines: nothing of it is in the world's file.
	var table = rig.table
	table.return_to_arena()
	rig.fake.feature_rows["PART_NEW"] = []
	rig.fake.mesh_bytes = Glb.alone("PART_NEW", [])
	var node := blank_part()
	table.seat(node)
	table.return_to_arena()
	await rig.frames(3)
	say("a new part that goes back at once is discarded", not is_instance_valid(node) and table.status().contains("discarded"))
	rig.fake.feature_rows["PART_NEW"] = [{"id": "s", "type": "sketch_3d", "locked": false, "produces": "none"}]
	rig.fake.sketches_3d = {"s": FakeSketch.new(small_portal())}
	node = blank_part()
	table.seat(node)
	await ready_on_table("PART_NEW")
	table.return_to_arena()
	await rig.frames(5)
	say("one that has something drawn goes to the world, where nothing of it shows", is_instance_valid(node) and node.get_node_or_null("SketchLines") == null and node.visible)
	for how in ["To arena", "closing", "letting go beyond the slab"]:
		if not is_instance_valid(node):
			node = blank_part()
		table.open()
		table.seat(node)
		if how == "To arena":
			table.return_to_arena()
		elif how == "closing":
			table.close()
		else:
			table.send_to_arena(table.pivot.global_position)
		await rig.frames(3)
		say("...on the table and off again before its features are read, by %s: it is kept" % how, is_instance_valid(node) and node.is_in_group("grabbable_parts"))
	table.open()
	node.queue_free()
	rig.fake.sketches_3d = {}
	rig.fake.feature_rows["PART_NEW"] = []
	await rig.frames(2)
	node = blank_part()
	table.seat(node)
	await ready_on_table("PART_NEW")
	await rig.ed.begin_sketch({"fixed": "XY"})
	table.manager.activate("rectangle")
	await rig.ed.session.tap({"uv": Vector2(-30, -20), "id": ""})
	await rig.ed.session.tap({"uv": Vector2(10, 14), "id": ""})
	await rig.ed.finish_sketch()
	table.build.clear() # (as when its features could not be read)
	table.return_to_arena()
	await rig.frames(3)
	say("a new part that a 2D sketch was drawn on is kept too", is_instance_valid(node) and node.is_in_group("grabbable_parts"))
	if is_instance_valid(node):
		node.queue_free()
	await rig.frames(2)


func no_axis_yet() -> void:
	## A tool asks for an axis when nothing of the part's sketches is there yet.
	rig.fake.mesh_bytes = part_of(0, "PART_BOX")
	rig.table.seat(rig.box)
	await ready_on_table("PART_BOX")
	rig.ed.rest_sketches_3d = null
	rig.ed.start_origin_pick()
	say("an axis can be asked for before the 3D sketches at rest are there", rig.ed.state == "pick_origin" and rig.table.status().begins_with("Aim at the X, Y or Z axis"))
	rig.ed.end_origin_pick()


func sketch_open() -> void:
	## The part goes with a sketch open that a body of it is made from.
	var table = rig.table
	var before := shape(rig.box)
	rig.fake.sketches_3d = {"s": FakeSketch.new(small_portal())}
	rig.fake.feature_rows["PART_BOX"] = [{"id": "s", "type": "sketch_3d", "locked": false, "produces": "none"}]
	await table.build.reload()
	DirtyMates.clear(rig.box)
	await ts.reopen("s")
	table.return_to_arena()
	await rig.frames(10)
	say("nothing changed in the open 3D sketch: the part goes back as it came", shape(rig.box).is_equal_approx(before) and not DirtyMates.is_dirty(rig.box))
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	await ts.reopen("s")
	ts.session.set_size("high", 55.0)
	rig.fake.mesh_bytes = part_of(1, "PART_BOX") # (the body follows the sketch)
	table.return_to_arena()
	await rig.frames(10)
	say("changed: the body in the world follows it", not shape(rig.box).is_equal_approx(before))
	say("...and its mates are to be done again, with the button for that", DirtyMates.is_dirty(rig.box) and table.enforce_button.target == rig.box)
	say("...and nothing is on the table", table.seated == null and table.table_copy == null)

	# --- 2D
	rig.fake.feature_rows["PART_BOX"] = []
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	var second := shape(rig.box)
	await rig.ed.begin_sketch({"fixed": "XY"})
	table.manager.activate("rectangle")
	await rig.ed.session.tap({"uv": Vector2(-30, -20), "id": ""})
	await rig.ed.session.tap({"uv": Vector2(10, 14), "id": ""})
	table.manager.deactivate()
	rig.fake.mesh_bytes = part_of(0, "PART_BOX")
	rig.main.document_dirty = false
	table.return_to_arena()
	say("a changed 2D sketch that is left open is a change to save", rig.main.document_dirty)
	await rig.frames(10)
	say("the same with a 2D sketch", not shape(rig.box).is_equal_approx(second) and shape(rig.box).is_equal_approx(before))


func only_looked_at() -> void:
	## A sketch is opened and left, and nothing changes: what the world has of the part is left alone, with its paint and with what is picked on it.
	var table = rig.table
	var main = rig.main
	DirtyMates.clear(rig.box)
	table.enforce_button.hide_button()
	rig.fake.mesh_bytes = part_of(0, "PART_BOX")
	var painted := ArrayMesh.new() # (paint puts the triangles of one look together)
	var surface := rig.box.mesh.surface_get_arrays(0)
	var corners: PackedInt32Array = surface[Mesh.ARRAY_INDEX]
	surface[Mesh.ARRAY_INDEX] = corners.slice(6) + corners.slice(0, 6)
	painted.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, surface)
	rig.box.mesh = painted
	for what in ["2D", "3D"]:
		table.seat(rig.box)
		await ready_on_table("PART_BOX")
		if what == "2D":
			await rig.ed.begin_sketch({"fixed": "XY"})
			await rig.ed.finish_sketch()
		else:
			rig.ed.sketch_changed()
		table.return_to_arena()
		await rig.frames(10)
		say("only looked at (%s): the body in the world is left as it is, with its mates" % what, rig.box.mesh == painted and not DirtyMates.is_dirty(rig.box) and table.enforce_button.target != rig.box)
	main.hide_bodies_of([rig.box], [str(rig.box.get_meta("body_ids")[0])])
	say("its body is hidden", HiddenBodies.shows_nothing(rig.box))
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	rig.ed.sketch_changed()
	rig.fake.mesh_bytes = part_of(1, "PART_BOX")
	table.return_to_arena()
	await rig.frames(10)
	say("a hidden body that changed counts: its mates are to be done again, and the button for that is there", DirtyMates.is_dirty(rig.box) and table.enforce_button.target == rig.box)
	main.swap_part_mesh([rig.box], part_of(0, "PART_BOX"))


func shape_on_its_way() -> void:
	## The part goes while its new shape is being fetched, and another takes its place.
	var table = rig.table
	var first := shape(rig.box)
	var other := shape(cylinder)
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	rig.fake.mesh_bytes = part_of(1, "PART_BOX")
	rig.fake.slow_mesh_frames = 12
	rig.ed.refresh_geometry()
	await rig.frames(1)
	table.return_to_arena()
	await rig.frames(30)
	say("the table is empty when the new shape comes: the world gets it", not shape(rig.box).is_equal_approx(first))
	first = shape(rig.box)
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	rig.fake.mesh_bytes = part_of(0, "PART_BOX")
	rig.ed.refresh_geometry()
	await rig.frames(1)
	table.return_to_arena()
	table.seat(cylinder)
	await rig.frames(30)
	say("another part is on the table: that one keeps its shape", table.seated == cylinder and shape(cylinder).is_equal_approx(other))
	say("...on the table too", table.table_copy.mesh.get_aabb().size.is_equal_approx(other))
	say("...and the one that left has its new one", not shape(rig.box).is_equal_approx(first))
	first = shape(rig.box)
	table.return_to_arena()
	await rig.frames(30)
	DirtyMates.clear(rig.box)
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	rig.fake.mesh_bytes = part_of(1, "PART_BOX")
	rig.ed.refresh_geometry()
	await rig.frames(1)
	table.return_to_arena()
	table.seat(rig.box)
	await rig.frames(40)
	say("...and its mates are to be done again, though nobody was there to be told", DirtyMates.is_dirty(rig.box))
	say("put back on the table at once: both show the new one", not shape(rig.box).is_equal_approx(first) and table.table_copy.mesh.get_aabb().size.is_equal_approx(shape(rig.box)))
	rig.fake.slow_mesh_frames = 0
	table.return_to_arena()

	# The part goes while Exit waits for the server: the first answer still has the old body.
	rig.fake.sketches_3d = {"s": FakeSketch.new(small_portal())}
	rig.fake.feature_rows["PART_BOX"] = [{"id": "s", "type": "sketch_3d", "locked": false, "produces": "none"}]
	table.seat(rig.box)
	await ready_on_table("PART_BOX")
	await ts.reopen("s")
	first = shape(rig.box)
	DirtyMates.clear(rig.box)
	table.enforce_button.hide_button()
	ts.session.set_size("high", 55.0)
	rig.fake.slow_frames = 10
	ts.session.set_size("high", 60.0)
	ts.exit()
	table.return_to_arena()
	var flagged_at_once: bool = DirtyMates.is_dirty(rig.box)
	rig.fake.mesh_bytes = part_of(0, "PART_BOX")
	await rig.frames(80)
	rig.fake.slow_frames = 0
	say("left while Exit waited: the new body comes later, and the button with it", not flagged_at_once and not shape(rig.box).is_equal_approx(first) and DirtyMates.is_dirty(rig.box) and table.enforce_button.target == rig.box)
