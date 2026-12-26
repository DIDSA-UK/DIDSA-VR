extends "res://tests/design_table_sketch3d.gd"
## What a 3D sketch of 300 lines costs the script each frame on the design table. The times are printed and not judged (they are this computer's, not a headset's, and
## without the drawing itself); what is checked is that nothing is worked out or built again that did not change.
## godot --headless --path . --script res://tests/design_table_sketch3d_speed.gd


static func rack():
	## 300 lines: posts and beams, 5 by 5 by 4, all square to each other, with a length on every tenth.
	var points := {}
	var lines := []
	var name := func(x: int, y: int, z: int) -> String: return "p%d%d%d" % [x, y, z]
	for x in 5:
		for y in 5:
			for z in 6:
				points[name.call(x, y, z)] = [10.0 + x * 40.0, y * 40.0, z * 40.0]
	for x in 5:
		for y in 5:
			for z in 6:
				for way in [[1, 0, 0], [0, 1, 0], [0, 0, 1]]:
					var to := [x + way[0], y + way[1], z + way[2]]
					if lines.size() < 300 and points.has(name.callv(to)):
						lines.append([name.call(x, y, z), name.callv(to)])
	var json: Dictionary = Portal.loose(points, lines).to_json()
	for i in json["lines"].size():
		var l: Dictionary = json["lines"][i]
		var k := 0
		for axis in 3:
			if points[l["a"]][axis] != points[l["b"]][axis]:
				k = axis
		json["relations"].append({"id": "r%d" % i, "kind": "same", "points": [l["a"], l["b"]], "lines": [], "axes": "xyz".erase(k), "part": null, "inferred": true})
		if i % 10 == 0:
			json["sizes"].append({"id": "s%d" % i, "kind": "length", "points": [], "lines": [l["id"]], "axis": "", "plane": "", "part": null, "value": 40.0, "label": null})
	return Portal.State.from_json(json)


## A server that knows the answer already: the test's own would take minutes over 300 lines.
class Known:
	extends "res://tests/helpers/fake_sketch3d.gd"

	func answer(id: String, _made := {}) -> Dictionary:
		var shared := {}
		var n := 0
		for p in state.points:
			shared[p["id"]] = [n + 1, n + 2, n + 3]
			n += 3
		return {"type": "sketch_3d", "id": id, "state": state.to_json(), "solved": true, "freedoms": 1, "free_point_ids": shared.keys(), "shared": shared, "dropped": [], "made": {}, "warnings": [],
				"locked": false, "produces": "sketch"}


func times(called: String, each: Callable, n := 60) -> Array:
	## Microseconds of the table editor's whole frame, for `n` frames, after `each.call(i)` moved something.
	var all := []
	for i in n:
		each.call(i)
		rig.r.set_meta("ui_hover", false)
		var from := Time.get_ticks_usec()
		rig.ed._process(0.011)
		all.append(Time.get_ticks_usec() - from)
	all.sort()
	print("TIME %s: middle %.2f ms, slowest of twenty %.2f ms" % [called, all[n / 2] / 1000.0, all[n * 19 / 20] / 1000.0])
	return all


func point_at(mm: Array, tip := false) -> void:
	var at := world(mm)
	var camera: Vector3 = rig.table._camera.global_position
	var dir := (at - camera).normalized()
	rig.r.global_transform = Transform3D(Basis.looking_at(dir, Vector3.UP), at - dir * (Feel.TIP_AHEAD if tip else 0.5))


func _init() -> void:
	rig = Rig.new()
	await rig.boot(self)
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d"]
	ts = rig.ed.sketch3d
	rig.fake.sketches_3d["old"] = Known.new(rack())
	rig.fake.feature_rows["PART_BOX"].append({"id": "old", "type": "sketch_3d"})
	await rig.table.build.reload()
	await ts.reopen("old")
	say("300 lines are open", ts.is_open() and state().lines.size() == 300)
	rig.table.process_mode = Node.PROCESS_MODE_DISABLED # (each frame is made by hand here)
	rig.ed.set_process(false)
	point_at([50, 80, 40])
	ts.hover()

	var built: Dictionary = ts.view.built.duplicate()
	times("a still hand", func(_i: int) -> void: pass)
	say("a still hand: nothing is built", ts.view.built == built)
	times("the laser before the first point", func(i: int) -> void: point_at([50 + i, 82, 40]))
	point_at([50, 80, 40])
	ts.hover()
	ts.press()
	ts.release()
	say("a run starts", ts.session.drawing.is_drawing())
	ts.hover() # (where it starts is marked)
	built = ts.view.built.duplicate()
	times("the laser with a line under way", func(i: int) -> void: point_at([52 + i, 84, 40]))
	say("...only what goes with the hand is built", ts.view.built["sketch"] == built["sketch"] and ts.view.built["marks"] == built["marks"] and ts.view.built["notes"] == built["notes"])
	times("the tip with a line under way", func(i: int) -> void: point_at([52 + i, 84, 40], true))
	ts.session.finish_run()
	ts.on_pad("select")
	ts.hover()
	built = ts.view.built.duplicate()
	times("Select, the laser over the lines", func(i: int) -> void: point_at([12 + 2 * i, 80, 40]))
	say("...the sketch and its labels are not built again", ts.view.built["sketch"] == built["sketch"] and ts.view.built["notes"] == built["notes"])
	point_at([50, 80, 40])
	ts.hover()
	ts.press()
	built = ts.view.built.duplicate()
	times("a point dragged", func(i: int) -> void: point_at([54 + i, 84, 40]))
	say("...the rest of the sketch is built once", ts.view.built["sketch"] == built["sketch"] + 1)
	ts._drop_drag()
	ts.release()
	times("everything built again, as after an edit", func(_i: int) -> void:
		ts._drawn_state = null
		ts._all_dirty(), 20)
	quit()
