extends "res://tests/e2e_design_table_sketch3d_refs.gd"
## With a real server: a part leaves the design table with a sketch open that a body follows, or before that body is made again after Exit, and the world still gets the
## body as it is now; Undo and Redo of a feature on one of the two bodies of another; and the numbers of edges and corners where three rounded edges meet, which the server
## counts and a mesh leaves out, are the ones a 3D sketch follows. Fake backend: tests/table_left_at_once.gd.
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_table_left_at_once.gd  (needs a running backend, see tests/README.md)


func _init() -> void:
	if not await boot_real():
		quit()
		return
	await box()
	await profile()
	await frame()
	await sweep()
	await left()
	rig.table.return_to_arena()
	await rig.table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	await two_bodies()
	rig.table.return_to_arena()
	await rig.table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	await round_corner()
	quit()


func on_table_again(node: MeshInstance3D) -> void:
	rig.table.seat(node)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and rig.table.build.loaded_part == rig.ed.part_id, 900)
	await rig.frames(10)


func left() -> void:
	## The tube's leg goes up from the top of the box, 40, and its first line is 50 long.
	var node: MeshInstance3D = rig.table.seated
	var top := node.get_aabb().end.z
	await ts.reopen(tube)
	var leg: Dictionary = state().sizes.filter(func(z: Dictionary) -> bool: return z["kind"] == "length" and is_equal_approx(z["value"], 50.0))[0]
	ts.session.set_size(leg["id"], 80.0)
	rig.table.return_to_arena()
	await rig.settle(func() -> bool: return node.get_aabb().end.z > top + 1.0, 900)
	say("left with the 3D sketch open: the tube in the world is as long as its path", rig.table.seated == null and absf(node.get_aabb().end.z - top - 30.0) < 0.01)
	await on_table_again(node)
	say("...and on the table again", rig.table.table_copy.mesh.get_aabb().is_equal_approx(node.mesh.get_aabb()))
	await ts.reopen(tube)
	ts.session.set_size(leg["id"], 100.0)
	ts.exit()
	await rig.settle(func() -> bool: return not ts.is_open(), 900)
	rig.table.return_to_arena()
	await rig.settle(func() -> bool: return node.get_aabb().end.z > top + 31.0, 900)
	say("left right after Exit, before the part is made again: the same", rig.table.seated == null and absf(node.get_aabb().end.z - top - 50.0) < 0.01)


func two_bodies() -> void:
	var ed = rig.ed
	await ed.begin_sketch({"fixed": "XY"})
	rig.table.manager.activate("rectangle")
	for at in [Vector2(0, 0), Vector2(20, 20), Vector2(40, 0), Vector2(60, 20)]:
		await ed.session.tap({"uv": at, "id": ""})
	rig.table.manager.activate("extrude")
	ed.options["boss"] = true
	ed.options["depth"] = 10.0
	await ed.apply_feature()
	await rig.settle(func() -> bool: return ed.state == "pick_plane" and not rig.table.is_blank(), 900)
	var second := edge_between(Vector3(60, 20, 0), Vector3(60, 20, 10))
	var body := {"edge_refs": [second], "radius": 2.0}
	var made: Dictionary = await ed.features.post(ed.part_id, {"ok": true, "error": "", "route": "fillet-features", "body": body})
	ed.feature_stack.append(made["id"])
	ed.created_requests[made["id"]] = {"type": "fillet", "route": "fillet-features", "body": body}
	await ed.refresh_geometry()
	var corners: PackedVector3Array = rig.table.table_copy.mesh.get_faces()
	say("two bodies of one extrude, a corner of one rounded", made["ok"] and str(second["body_id"]).contains("#") and edge_between(Vector3(60, 20, 0), Vector3(60, 20, 10)).is_empty())
	await ed.undo()
	await ed.undo()
	say("both taken back", rig.table.is_blank())
	await ed.redo()
	await ed.redo()
	say("...and done again, with the corner rounded", not ed.can_redo() and rig.table.table_copy.mesh.get_faces() == corners)


func round_corner() -> void:
	await box()
	var refs := []
	for from in [Vector3(80, 0, 40), Vector3(0, 50, 40), Vector3(80, 50, 0)]:
		refs.append(edge_between(from, Vector3(80, 50, 40)))
	var rounded: Dictionary = await post("fillet-features", {"edge_refs": refs, "radius": 5.0})
	await rig.ed.refresh_geometry()
	var topology: Dictionary = rig.table.table_copy.get_meta("topology")
	var body_id: String = topology.keys()[0]
	var points := []
	var relations := []
	var wanted := {}
	for kind in ["edge", "vertex"]:
		var all: Dictionary = topology[body_id]["edges" if kind == "edge" else "vertices"]
		for i in all:
			var id := "%s%s" % [kind, i]
			var place: Vector3 = all[i][all[i].size() / 2] if kind == "edge" else all[i]
			wanted[id] = place
			points.append({"id": id, "x": place.x, "y": place.y, "z": place.z})
			relations.append({"id": "r" + id, "kind": "on_edge" if kind == "edge" else "follow", "points": [id], "part": {kind: {"body_id": body_id, "shape_type": kind, "index": int(i)}}})
	var made: Dictionary = await post("sketch-3d-features", {"state": {"points": points, "lines": [], "relations": relations, "sizes": []}})
	var off := 0.0
	for id in wanted:
		var there := place(made["json"], id) if made["ok"] else G.v(NAN, NAN, NAN)
		off = maxf(off, Vector3(there[0], there[1], there[2]).distance_to(wanted[id])) if is_finite(there[0]) else INF
	say("where three rounded edges meet, the server means the same edges and corners by their numbers", rounded["ok"] and topology[body_id]["edges"].size() > 12 and off < 0.01)
	if not made["ok"] or off >= 0.01:
		print("  ", made["error"], " off by ", off, " of ", wanted.size())
