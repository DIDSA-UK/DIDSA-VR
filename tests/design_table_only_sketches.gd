extends "res://tests/design_table_sketch3d.gd"
## A part that has only sketches is not lost by accident: the first To arena, close or letting go beyond the slab keeps it on the table and says so, the second with
## nothing done in between discards it. Fake backend. godot --headless --path . --script res://tests/design_table_only_sketches.gd

const ASKED := "This part has only sketches. Do it again to discard it."


func fresh(sketches := {}) -> Node3D:
	## The box as a new part without a body, with these 3D sketches (id -> State).
	if rig.table.seated != null:
		rig.table.seated.set_meta("blank", false)
		rig.table.return_part()
	if not rig.table.is_open():
		rig.table.open()
	rig.fake.sketches_3d = {}
	rig.fake.feature_rows["PART_BOX"] = []
	for id in sketches:
		rig.fake.sketches_3d[id] = FakeSketch.new(sketches[id])
		rig.fake.feature_rows["PART_BOX"].append({"id": id, "type": "sketch_3d", "locked": false, "produces": "none"})
	if not is_instance_valid(rig.box) or rig.box.is_queued_for_deletion():
		var again: MeshInstance3D = rig.main.add_blank_part(rig.owner_id, "occ_box", Transform3D.IDENTITY)
		rig.box = again
	rig.box.set_meta("blank", true)
	rig.table.seat(rig.box)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await rig.table.build.reload()
	await rig.frames(3)
	return rig.box


static func empty_glb() -> PackedByteArray:
	## A part without a body, as the server sends it (as in new_document.gd).
	var json := '{"asset":{"version":"2.0"},"scene":0,"scenes":[{"nodes":[0]}],"nodes":[{"extras":{"owner_part_id":"root","occurrence_id":""}}]}'.to_utf8_buffer()
	while json.size() % 4 != 0:
		json.append(0x20)
	var head := PackedByteArray()
	head.resize(20)
	for at in [[0, 0x46546C67], [4, 2], [8, 20 + json.size()], [12, json.size()], [16, 0x4E4F534A]]:
		head.encode_u32(at[0], at[1])
	return head + json


func kept() -> bool:
	return rig.table.is_open() and rig.table.seated != null and rig.table.status() == ASKED


func gone() -> bool:
	return rig.table.seated == null and rig.table.status().contains("discarded")


func _init() -> void:
	rig = Rig.new()
	await rig.boot(self)
	ts = rig.ed.sketch3d
	rig.fake.track_rows = true
	rig.fake.mesh_bytes = empty_glb()
	rig.fake.api_features = ["sketch_3d"]
	await rig.ed.load_server_features()

	await fresh()
	rig.table.return_to_arena()
	say("a new part with nothing drawn goes at once", gone())
	await fresh({"s": Portal.State.new()})
	rig.table.return_to_arena()
	say("...and with an empty 3D sketch", gone())

	await fresh({"s": small_portal()})
	rig.table.return_to_arena()
	say("To arena keeps a part with a 3D sketch, and says so", kept())
	rig.table.return_to_arena()
	say("...and the second time discards it", gone())

	await fresh({"s": small_portal()})
	rig.table.close()
	say("closing keeps it, and the table stays", kept())
	rig.table.close()
	say("...and the second time closes", not rig.table.is_open() and rig.table.seated == null)

	await fresh({"s": small_portal()})
	var far: Vector3 = Vector3(rig.table.slab_size.x * 2.0, 0.3, 0.0)
	rig.table.pivot.position = far
	rig.table.send_to_arena(rig.table.pivot.global_position)
	say("let go beyond the slab: back over it", kept() and rig.table.pivot.position.x < far.x / 2.0)
	rig.table.send_to_arena(rig.table.pivot.global_position)
	say("...and the second time it goes", gone())

	await fresh({"s": small_portal()})
	rig.table.return_to_arena()
	rig.table.close()
	say("another way of leaving counts as the second time", not rig.table.is_open())

	await fresh({"s": small_portal()})
	rig.table.return_to_arena()
	await ts.reopen("s")
	rig.table.return_to_arena()
	say("something was done in between: asked again", kept() and ts.is_open())
	ts.session.set_size("high", 55.0)
	await settled()
	rig.table.return_to_arena()
	say("...and again after a change in the open sketch, which stays open", kept() and ts.is_open())
	await pad("exit")
	await rig.frames(3)
	rig.table.return_to_arena()
	say("...and after Exit sketch", kept())
	rig.table.return_to_arena()
	say("...and then it goes", gone())

	await fresh()
	await ts.start()
	rig.table.return_to_arena()
	say("a new 3D sketch with nothing in it does not keep the part", gone())
	await rig.frames(5)
	await fresh()
	await ts.start()
	await tip_to([0, 20, 0])
	await type("40")
	await pull()
	rig.fake.slow_frames = 6
	ts.exit()
	await rig.settle(func() -> bool: return not ts.is_open())
	rig.table.return_to_arena()
	say("asked too while the part is still being rebuilt after Exit", kept())
	rig.fake.slow_frames = 0
	await rig.frames(20)

	# --- 2D
	await fresh()
	await rig.ed.begin_sketch({"fixed": "XY"})
	rig.table.return_to_arena()
	say("an empty 2D sketch does not keep the part", gone())
	await fresh()
	await rig.ed.begin_sketch({"fixed": "XY"})
	rig.table.manager.activate("rectangle")
	await rig.ed.session.tap({"uv": Vector2(-30, -20), "id": ""})
	await rig.ed.session.tap({"uv": Vector2(10, 14), "id": ""})
	rig.table.manager.deactivate()
	rig.table.return_to_arena()
	say("an open 2D sketch with a rectangle does", kept() and rig.ed.session != null)
	await rig.ed.finish_sketch()
	rig.fake.feature_rows["PART_BOX"].append({"id": "f1", "type": "sketch", "sketch_id": "sk1", "locked": false, "produces": "none"}) # (the fake makes no row of its own)
	await rig.table.build.reload()
	await rig.frames(10)
	rig.table.return_to_arena()
	say("...and a closed one", kept())
	await rig.ed.begin_sketch({"fixed": "XZ"})
	await rig.ed.finish_sketch()
	rig.table.return_to_arena()
	say("...asked again when a sketch was opened and left in between", kept())
	await fresh()
	rig.fake.points.clear()
	rig.fake.entities.clear()
	await rig.ed.begin_sketch({"fixed": "XY"})
	rig.table.manager.activate("point")
	await rig.ed.session.tap({"uv": Vector2(12, 8), "id": ""})
	rig.table.manager.deactivate()
	rig.table.return_to_arena()
	say("one point in a 2D sketch counts", not rig.ed.session.has_geometry() and kept())

	# --- where the table can not refuse
	rig.table.close(true)
	say("a session that takes the table away does not ask", not rig.table.is_open() and rig.table.seated == null)
	await fresh({"s": small_portal()})
	rig.table.on_model_replaced()
	say("nor does another model", rig.table.seated == null)
	quit()
