extends SceneTree
## A frame on the design table, with the fake backend (tests/helpers/fake_frames.gd): from the Fabrication tile to Done and back in with Edit, the laser on lines, members, joints, the
## small models and an edge, whole sketches, the section and cut list windows, B, Undo and Redo, a refusal, a server that fails, and a part that goes in the middle.
## godot --headless --path . --script res://tests/design_table_fabrication.gd

const Rig := preload("res://tests/helpers/table_rig.gd")
const Portal := preload("res://tests/helpers/sketch3d_hand.gd")
const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const Store := preload("res://scripts/design_table/fabrication/section_store.gd")
const SKETCH := "posts"

var rig: Rig
var frame ## table_frame.gd
var fake ## fake_frames.gd
var side := 0.0
var points := {}


func say(label: String, ok: bool) -> void:
	print("SMOKE %s: %s" % [label, ok])


func world(mm: Array) -> Vector3:
	return rig.table.table_copy.global_transform * Vector3(mm[0], mm[1], mm[2])


func laser_to(mm: Array, off := 0.5) -> void:
	var at := world(mm)
	var camera: Vector3 = rig.table._camera.global_position
	await rig.aim(at + (camera - at).normalized() * off, at)


func on_line(line: String, part := 0.4) -> Array:
	var a: Array = points[line[0]]
	var b: Array = points[line[1]]
	return range(3).map(func(i: int) -> float: return lerpf(a[i], b[i], part))


func settled() -> void:
	if frame.is_open():
		await frame.run.settled()
	await rig.frames(2)


func pull_line(line: String, part := 0.4) -> void:
	await laser_to(on_line(line, part))
	if frame.is_open() and not (frame.pointed.has("line") or frame.pointed.has("member")):
		print("  (the laser is on no line at %s: %s, on a panel %s)" % [line, frame.pointed, rig.r.get_meta("ui_hover", false)])
	await rig.pull()
	await settled()


func option(id: String) -> void:
	await rig.ed.on_option(id)
	await settled()


func options() -> Array:
	return frame.options().map(func(o: Dictionary) -> String: return o["id"])


func text_of(id: String) -> String:
	for o in frame.options():
		if o["id"] == id:
			return o["text"]
	return ""


func b() -> void:
	rig.r.button_pressed.emit("by_button")
	rig.r.button_released.emit("by_button")
	await rig.frames(2)


func opened() -> bool:
	return await rig.settle(func() -> bool: return frame.is_open())


func shut() -> bool:
	var done := await rig.settle(func() -> bool: return not frame.is_open())
	await rig.frames(6)
	return done


func id_of(line: String) -> String:
	return FrameState.member_id("%s/%s" % [SKETCH, line])


func members() -> Array:
	return frame.run.answer.get("members", []).map(func(m: Dictionary) -> String: return m["id"])


func said(words: String) -> bool:
	return rig.table.status().contains(words)


func mesh_requests() -> Array:
	return rig.calls_to("assembly-mesh.glb").map(func(c: Array) -> String: return c[0])


func boot_fake(size := 1.0) -> void:
	## A part with a 3D sketch beside it: two posts, a beam between them and a post on its own. `size`: how much larger than the least.
	rig = Rig.new()
	await rig.boot(self)
	frame = rig.ed.frame
	fake = rig.fake.frames
	rig.fake.track_rows = true
	rig.fake.filtered_mesh_bytes = rig.fake.mesh_bytes
	rig.ed.preview_enabled = false
	side = rig.table.table_copy.get_aabb().end.x + 30.0
	points = {"a": [0, 0, 0], "b": [0, 90, 0], "c": [80, 90, 0], "d": [80, 0, 0], "e": [40, 90, -60], "f": [40, 0, -60]}
	for p in points:
		points[p] = [side + points[p][0] * size, points[p][1] * size, points[p][2] * size]
	var state := Portal.loose(points, [["a", "b"], ["b", "c"], ["c", "d"], ["e", "f"]])
	fake.lines_of = func(sketch: String) -> Array: return ["ab", "bc", "cd", "ef"] if sketch == SKETCH else []
	fake.place_of = func(line: String) -> Variant:
		return [points[line.get_file()[0]], points[line.get_file()[1]]] if line.begins_with(SKETCH) else [[0, 0, 0], [50, 0, 0]]
	fake.corners = [{"ends": [id_of("ab") + ":b", id_of("bc") + ":a"], "at": points["b"], "kind": "mitre"}, {"ends": [id_of("bc") + ":b", id_of("cd") + ":a"], "at": points["c"], "kind": "mitre"}]
	rig.fake.feature_rows["PART_BOX"] = [{"id": SKETCH, "type": "sketch_3d", "state": state.to_json(), "warnings": []}]
	await rig.table.build.reload()
	await rig.frames(6)

class SlowOutline:
	extends "res://scripts/design_table/fabrication/frame_api.gd"
	var real
	var hold: Dictionary
	var tree: SceneTree

	func _init(p_real, p_hold: Dictionary, p_tree: SceneTree) -> void:
		super(p_real.cad)
		real = p_real
		hold = p_hold
		tree = p_tree

	func outline(shape: String, dims: Dictionary) -> Dictionary:
		while hold["hold"]:
			await tree.process_frame
		return await real.outline(shape, dims)


func _init() -> void:
	await boot_fake()
	await no_server()
	await in_and_section()
	await lines()
	await done()
	await edit()
	await joints()
	await member()
	await several()
	await cut_list()
	await whole()
	await edge()
	await undone()
	await cancelled()
	await made_again()
	await refused()
	await blocked()
	await leaving()
	await in_view()
	await quick()
	await cut_short()
	quit()


func no_server() -> void:
	rig.table.manager.activate("fabrication")
	await rig.settle(func() -> bool: return rig.table.active_tool == "")
	say("a server without frames: the tile says so and goes off", said("does not make frames") and not frame.is_open() and rig.ed.state == "pick_plane")
	rig.fake.api_features = ["sketch_3d", "fabrications", "sections", "mesh.changed", "cut_list"]


func in_and_section() -> void:
	frame.store = Store.new()
	rig.table.manager.activate("fabrication")
	say("Fabrication opens a frame", await opened() and rig.ed.state == "fabrication" and rig.table.active_tool == "fabrication")
	await rig.frames(3)
	var w = frame.section_window
	say("...and with no section used before, asks for one", w != null and w.is_open() and w._use.disabled and said("Choose a section"))
	await laser_to(on_line("ab"))
	await rig.pull()
	say("...a line is not taken without one", frame.run.state.is_empty() and said("Choose a section first"))
	w.set_page("shs_cold")
	var size: Button = null
	for grid in w._list.get_children():
		if grid is GridContainer:
			for one in grid.get_children():
				if one.text == "SHS 50x50x3":
					size = one
	say("the window lists the sizes of a family", size != null)
	size.pressed.emit()
	await rig.frames(3)
	say("...a pull on one draws it, with its weight", w._name.text == "SHS 50x50x3" and w._drawing.outline.has("loops") and w._facts.text.contains("kg/m"))
	say("...in steel, without being told", w.choice["material"]["name"].contains("Steel"))
	w._use.pressed.emit()
	await rig.frames(2)
	say("Use it: the panel names it, and the window goes", not w.is_open() and text_of("frame_section") == "Section: SHS 50x50x3")
	var slow := {"hold": true}
	var real_api = w.api
	w.api = SlowOutline.new(real_api, slow, self)
	var was: Dictionary = w._outline_of["section"]
	var other: Dictionary = was.duplicate(true)
	other["name"] = "Another"
	w._draw_section(other)
	w._draw_section(was)
	slow["hold"] = false
	await rig.frames(4)
	say("a drawing that comes late does not take the place of the one chosen since", w._outline_of["section"] == was)
	w.api = real_api
	say("...it is the first of those used last", frame.store.recent.size() == 1 and frame.store.recent[0]["section"]["name"] == "SHS 50x50x3")


func lines() -> void:
	await laser_to(on_line("ab"))
	say("a line lights under the laser", rig.ed.hovering and frame.pointed.get("line", {}).get("ref", {}).get("sketch_3d_line_id", "ab") == "ab")
	await rig.pull()
	await settled()
	say("...a pull makes a member of it", fake.calls == ["create 1"] and members() == [id_of("ab")])
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 1)
	say("...which is drawn without fetching the part again", frame.view.bodies.size() == 1 and mesh_requests().filter(func(p: String) -> bool: return p.contains("frame-1")).is_empty())
	await pull_line("bc")
	await pull_line("cd")
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 3)
	say("three lines are three members, by one call each", fake.calls == ["create 1", "state 2", "state 3"] and frame.view.bodies.size() == 3)
	say("...only what changed is sent again", fake.meshed[-1]["known"].size() == 2)
	say("the panel says how many and how heavy", rig.ed.selection_summary()[0].begins_with("3 members, "))
	say("a dot is at each of the two joints", frame.dots._joints.size() == 2)
	say("the table fits what is made", rig.table.sight.content_box().end.x > side + 80.0)
	rig.ed.undo()
	await settled()
	say("Undo on the deck takes the last one out", members().size() == 2 and rig.ed.can_redo())
	rig.ed.redo()
	await settled()
	say("...and Redo puts it back", members().size() == 3)


func done() -> void:
	var before := mesh_requests().size()
	await option("apply")
	say("Done closes it, and the tile goes off", await shut() and rig.table.active_tool == "" and rig.ed.state == "pick_plane")
	say("...the part is fetched once", mesh_requests().size() == before + 1)
	say("...the frame is a row of the BUILD tree", rig.table.build.row("frame-1").get("type") == "fabrication" and rig.table.build.name_of_feature("frame-1") == "Fabrication 1")
	say("...the row says what it is", rig.ed.tools["fabrication"].summary(rig.table.build.row("frame-1"), []) == "3 members, SHS 50x50x3")
	say("...Undo has it as one step", rig.ed.feature_stack.back() == "frame-1" and rig.ed.can_undo())


func edit() -> void:
	rig.table.build.select("frame-1")
	say("its row can be edited", rig.table.build.can_edit("frame-1"))
	rig.table.build.edit_selected()
	say("Edit opens the frame that is there", await opened() and frame.editing() and members().size() == 3)
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 3)
	await rig.frames(6)
	say("...the table's copy is without it, and its members are drawn", mesh_requests()[-1].contains("rollback_excluded_feature_ids=frame-1") and frame.view.bodies.size() == 3)
	say("...lines taken next are of its section", frame.run.section["section"]["name"] == "SHS 50x50x3")
	say("...its row says that it is open", frame.left_out() == ["frame-1"])


func joints() -> void:
	await laser_to(points["b"])
	say("the laser finds a joint before the lines that meet there", frame.pointed.get("joint", []).size() == 2)
	await rig.pull()
	await rig.settle(func() -> bool: return frame.joint != null and not frame.joint.options.is_empty())
	await rig.frames(3)
	say("...its panel has the ways to make it", frame.joint != null and options().has("joint:0") and options().has("joint:2"))
	say("...and each stands on the table as a small model", frame.models.plates.size() == 3)
	var at: Vector3 = frame.models.plates[1]["node"].global_position
	var camera: Vector3 = rig.table._camera.global_position
	await rig.aim(at + (camera - at).normalized() * 0.4, at)
	say("...which the laser finds", frame.pointed.get("option", -1) == 1)
	await rig.pull()
	await settled()
	say("...and a pull makes the corner that way", fake.feature("frame-1")["joints"][0]["kind"] == "through")
	say("...only the bodies of that corner are sent again", fake.meshed[-1]["known"].size() == 3)
	say("the frame stays at that joint", frame.joint != null and frame.joint.now() == 1)
	await option("joint_like")
	say("Same for the others does the other corner too", fake.feature("frame-1")["joints"].all(func(j: Dictionary) -> bool: return j["kind"] == "through"))
	await option("joint_gap")
	await type("3")
	say("a gap is typed for it", fake.feature("frame-1")["joints"][0]["gap"] == 3.0)
	await option("joint_gap")
	frame.run.set_focus({"joint": fake.feature("frame-1")["joints"][1]["ends"]})
	await rig.frames(2)
	await type("7")
	say("...and one that is typed for a joint that was left meanwhile is no other's", fake.feature("frame-1")["joints"].all(func(j: Dictionary) -> bool: return j["gap"] != 7.0))
	frame.run.set_focus({"joint": fake.feature("frame-1")["joints"][0]["ends"]})
	await rig.frames(2)
	say("B is the frame's while a joint is in hand", frame.owns_b())
	await b()
	say("...and goes back to the frame", frame.joint == null and options().has("frame_section") and frame.is_open() and frame.models.plates.is_empty())
	say("...then it is not", not frame.owns_b())


func type(text: String) -> void:
	var keys = rig.main._keyboard
	keys._text = text
	keys._key_pressed("OK")
	await settled()


func member() -> void:
	await pull_line("bc", 0.5)
	say("a pull on a line that is a member opens the member", frame.member != null and frame.member.ids == [id_of("bc")] and members().size() == 3)
	say("...its panel says its length", rig.ed.selection_summary()[0].contains("80 mm"))
	await option("size:1")
	var its: Array = fake.feature("frame-1")["members"].filter(func(m: Dictionary) -> bool: return m["id"] == id_of("bc"))
	say("Size up gives it the next size, and only it", its[0]["section"] != fake.feature("frame-1")["members"][0]["section"])
	frame.ask_section()
	await rig.frames(2)
	var open_for_it: bool = frame.section_window.is_open()
	frame.run.set_focus({"members": [id_of("ab")]})
	await rig.frames(2)
	say("the section window for a member goes when another is taken", open_for_it and not frame.section_window.is_open())
	frame.run.set_focus({"members": [id_of("bc")]})
	await rig.frames(2)
	await option("turn:90")
	await option("member_turn")
	await type("30")
	say("it is turned", FrameState.new(fake.frames["frame-1"]).choice_of(id_of("bc"))["turn"] == 30.0)
	await option("member_place")
	var w = frame.section_window
	await rig.frames(3)
	say("a point of the section can be pointed out for its line", w.is_open() and w.placing and w._drawing.places.size() > 9)
	var first: Dictionary = w._drawing.places[0]
	var click := InputEventMouseButton.new()
	click.pressed = true
	click.button_index = MOUSE_BUTTON_LEFT
	click.position = w._drawing.pixel_of(first)
	w._drawing._gui_input(click)
	await settled()
	var now := FrameState.new(fake.frames["frame-1"]).choice_of(id_of("bc"))
	say("...and there it runs", FrameState.anchor_of(now) == first["anchor"] and FrameState.shift_of(now).is_equal_approx(first["shift"]))
	await b()
	say("B closes that window first", not w.is_open() and frame.member != null)
	await option("go_joint:%s" % ",".join([id_of("ab") + ":b", id_of("bc") + ":a"]))
	say("a member leads to its joints", frame.joint != null)
	await b()
	await pull_line("ab", 0.3)
	await option("member_out")
	say("Take out takes it out", members().size() == 2 and not members().has(id_of("ab")) and frame.member == null)
	rig.ed.undo()
	await settled()
	say("...with one Undo it is back", members().size() == 3)


func several() -> void:
	## A shift that is typed for two members leaves each its own point and its other shift.
	var was: FrameState = frame.run.state
	frame.run.set_focus({"members": [id_of("cd")]})
	await option("member_centroid")
	await option("member_up")
	await type("10")
	frame.run.set_focus({"members": [id_of("ab"), id_of("cd")]})
	await option("member_across")
	await type("5")
	var place := func(line: String) -> Array:
		var now := FrameState.new(fake.frames["frame-1"]).choice_of(id_of(line))
		return [FrameState.anchor_of(now), FrameState.shift_of(now)]
	say("a shift for several members is the only thing that changes", place.call("ab") == [5, Vector2(5, 0)] and place.call("cd") == ["centroid", Vector2(5, 10)])
	frame.run.change(was)
	frame.run.set_focus({})
	await settled()


func cut_list() -> void:
	await option("frame_cut_list")
	var w = frame.cut_list
	await rig.settle(func() -> bool: return w.list != null)
	say("the cut list opens beside the table", w.is_open() and w._row_of.size() > 0 and w._about.text != "")
	var first: Dictionary = w.list.items()[0]
	w._row_of[int(first["item"])].pressed.emit()
	say("a row that is pulled on is lit", w.chosen == int(first["item"]) and w._row_of[w.chosen].button_pressed)
	var asked: int = fake.listed.size()
	w.buying = true
	w._fill()
	say("the other page is what to buy", w._rows.get_child_count() > 2)
	w.store.set_buying("stock_mm", 1000.0)
	w.refresh()
	await rig.settle(func() -> bool: return fake.listed.size() > asked)
	await rig.frames(2)
	say("bars of another length are asked for", fake.listed[-1]["stock_mm"] == 1000.0 and w.list.too_long().size() == 1)
	asked = fake.listed.size()
	await option("frame_gap")
	await type("2")
	await rig.frames(3)
	say("a change of the frame brings a new list", fake.listed.size() == asked + 1)
	await option("frame_cut_list")
	say("the button puts it away again", not w.is_open())


func whole() -> void:
	await option("frame_whole")
	say("Whole sketch, with one in view, takes it at once", members().size() == 4 and fake.frames["frame-1"]["sources"].size() == 1 and text_of("frame_whole") == "Take sketch out")
	await pull_line("ef")
	await option("member_out")
	say("...a line taken out of it is an exception", members().size() == 3 and fake.frames["frame-1"]["sources"].size() == 1)
	await option("frame_whole")
	say("Take sketch out empties the frame", frame.run.state.is_empty())
	rig.ed.undo()
	await settled()


func edge() -> void:
	var bodies: Dictionary = rig.table.table_copy.get_meta("topology", {})
	for body in bodies:
		var kinds: Dictionary = bodies[body].get("edge_kinds", {})
		for i in kinds:
			if kinds[i] == "line" and frame.run.state.sources().size() < 2:
				var segments: PackedVector3Array = bodies[body]["edges"][i] if bodies[body].has("edges") else PackedVector3Array()
				if segments.size() >= 2:
					var mid := segments[0].lerp(segments[-1], 0.5)
					await laser_to([mid.x, mid.y, mid.z])
					if frame.pointed.get("line", {}).has("ref") and frame.pointed["line"]["ref"].get("edge_ref") != null:
						await rig.pull()
						await settled()
	var sources: Array = frame.run.state.sources()
	say("a straight edge of the part is a line too", sources.any(func(s: Dictionary) -> bool: return s.has("line") and s["line"] is Dictionary and s["line"].get("edge_ref") != null))


func undone() -> void:
	var sent: Dictionary = frame.run.state.json
	await option("apply")
	say("an edit is one step for Undo, both ways", await shut() and rig.ed.feature_stack.back() is Dictionary and rig.ed.feature_stack.back()["kind"] == "edit")
	await rig.ed.undo()
	await rig.frames(4)
	say("...Undo puts the frame back", fake.frames["frame-1"]["sources"].size() == 3 and fake.frames["frame-1"].get("joints", []).is_empty())
	await rig.ed.redo()
	await rig.frames(4)
	say("...Redo has it as it was left", FrameState.new(fake.frames["frame-1"]).same(FrameState.new(sent)))


func cancelled() -> void:
	frame.reopen("frame-1")
	await opened()
	var was := FrameState.new(fake.frames["frame-1"])
	await option("frame_gap")
	await type("9")
	await option("frame_cancel")
	say("Cancel asks once more when something was changed", frame.is_open() and said("Press Cancel again"))
	await option("frame_cut_list")
	await rig.settle(func() -> bool: return frame.cut_list.list != null)
	await rig.frames(4)
	var asked: int = fake.listed.size()
	await option("frame_cancel")
	await rig.settle(func() -> bool: return fake.listed.size() > asked)
	say("...the cut list is fetched again", fake.listed.size() > asked)
	frame.cut_list.close()
	say("...and then it is as it was", await shut() and FrameState.new(fake.frames["frame-1"]).same(was) and rig.table.active_tool == "")
	rig.table.manager.activate("fabrication")
	await opened()
	say("a new frame starts with the section used last", not frame.run.section.is_empty())
	rig.table.manager.deactivate()
	say("the tile pressed again is Done: with nothing taken nothing is made", await shut() and fake.frames.size() == 1 and said("No line was taken"))


func made_again() -> void:
	## Every line of a frame that is there taken out, and Done: it goes, but no answer comes. Then Cancel.
	rig.ed.feature_stack.clear()
	rig.ed.feature_stack.append("frame-1")
	frame.reopen("frame-1")
	await opened()
	var was := FrameState.new(fake.frames["frame-1"])
	var none: FrameState = frame.run.state
	for source in was.sources():
		none = none.without_source(source["id"])
	frame.run.change(none)
	await settled()
	fake.lost = ["delete"]
	await option("apply")
	fake.lost = []
	say("a frame that goes without an answer stays open", frame.is_open() and not fake.frames.has("frame-1"))
	await option("frame_cancel")
	await option("frame_cancel")
	say("...Cancel makes it again", await shut() and fake.frames.size() == 1 and FrameState.new(fake.frames.values()[0]).same(was))
	say("...and Undo does not try the one that is gone", rig.ed.feature_stack.is_empty() and said("The frame is as it was"))
	# Deleted in the other app, and with it what was built on it.
	var id: String = fake.frames.keys()[0]
	rig.ed.feature_stack.assign([SKETCH, id, "on-the-frame", {"kind": "edit", "id": "on-the-frame", "type": "fillet", "payload": {}}])
	frame.reopen(id)
	await opened()
	var kept: Dictionary = fake.frames[id]
	fake.frames.erase(id)
	frame.run.change(frame.run.state.with_gap(7.0))
	rig.table.manager.deactivate()
	say("a frame that somebody else deleted stays away after Done, and that is said", await shut() and fake.frames.is_empty() and said("deleted somewhere else"))
	say("...and Undo tries nothing that went with it", rig.ed.feature_stack == [SKETCH])
	fake.frames["frame-1"] = kept
	rig.ed.feature_stack.clear()
	frame.reopen("frame-1")
	await opened()
	fake.frames.erase("frame-1")
	frame.run.change(frame.run.state.with_gap(8.0))
	await settled()
	var told: bool = frame.run.deleted and frame.run.error.contains("deleted somewhere else")
	await option("frame_cancel")
	say("...after Cancel too, and it is pressed only once", told and await shut() and fake.frames.is_empty() and said("deleted somewhere else"))
	fake.frames["frame-1"] = kept
	await rig.table.build.reload()


func refused() -> void:
	rig.table.manager.activate("fabrication")
	await opened()
	fake.before = func(_call: String) -> Variant: return {"ok": false, "code": 0, "json": null, "error": "network error (result 4)"}
	await pull_line("ef")
	say("with no answer from the server it says so, and can be tried again", frame.run.can_retry and options()[0] == "frame_retry")
	await option("apply")
	say("...Done does not close it, and the tile stays on", frame.is_open() and rig.table.active_tool == "fabrication")
	fake.before = Callable()
	await option("frame_retry")
	say("...Try again does it", members() == [id_of("ef")] and not options().has("frame_retry"))


func blocked() -> void:
	rig.table.manager.activate("extrude")
	await rig.frames(4)
	say("another tool waits for Done", frame.is_open() and rig.table.active_tool == "fabrication" and said("Press Done first"))
	await rig.table.build.select(SKETCH)
	var asked: int = rig.fake.calls.size()
	await rig.table.build.delete_selected()
	await rig.table.build.delete_selected()
	say("...and Delete in the Build tree", said("Press Done first") and rig.table.build.delete_armed_id == "" and rig.fake.calls.size() == asked and rig.table.build.index_of(SKETCH) >= 0)
	say("...a sketch too", not await rig.ed.begin_sketch({"fixed": "XY"}) and not await rig.ed.sketch3d.start())


func leaving() -> void:
	rig.table.return_part()
	await rig.frames(12)
	say("a part that leaves keeps the frame that was open", not frame.is_open() and fake.frames.size() == 2 and rig.table.active_tool == "")
	rig.table.seat(rig.box)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await rig.frames(4)
	var last: String = fake.frames.keys()[-1]
	frame.reopen(last)
	await opened()
	frame.dropped([last])
	say("a frame whose row is deleted closes", not frame.is_open() and rig.ed.state == "pick_plane")


func in_view() -> void:
	## A joint that is looked at from near: letting go of the part does not take it away.
	frame.reopen(fake.frames.keys()[0])
	await opened()
	await rig.settle(func() -> bool: return frame.drawn_box() != null)
	var c := Vector3(points["c"][0], points["c"][1], points["c"][2])
	var pose: Dictionary = rig.table.sight.fit_pose(AABB(c, Vector3.ZERO).grow(4.0))
	rig.table._animate_pose(pose["rotation"], pose["centre"], pose["scale"])
	await rig.settle(func() -> bool: return rig.table.sight.box().contains(world(points["c"])) and rig.table.sight.large)
	await rig.frames(10)
	say("(near a joint, nothing else of the part is in view)", rig.table.sight.large and not rig.table.sight.part_lines().shows_in(rig.table.sight.box().seen_from(rig.table.table_copy.global_transform)))
	say("the members of the open frame count as in view", rig.table.sight.shift_into_view() == Vector3.ZERO)
	var edges: int = frame.drawn_edges().size()
	await rig.frames(10)
	say("...and looking changes nothing of them", edges > 0 and frame.drawn_edges().size() == edges)
	await option("frame_cancel")
	await shut()


func quick() -> void:
	## Done before the picture without the frame has come: that one is not put on the table any more.
	await rig.frames(40)
	rig.fake.slow_mesh_frames = 20
	var asked := mesh_requests().size()
	frame.reopen(fake.frames.keys()[0])
	await opened()
	var whole: Mesh = rig.box.mesh
	rig.table.manager.deactivate()
	await shut()
	await rig.frames(40)
	# Two asked for, one after the other, and the second is not answered: the first does not say that the picture is there.
	await rig.table.build.reload()
	rig.table.build.rollback_to = SKETCH
	var told := []
	var ask := func() -> void: told.append(await rig.ed.refresh_view())
	rig.fake.slow_mesh_frames = 5
	ask.call()
	rig.fake.slow_mesh_frames = 200
	ask.call()
	await rig.frames(15)
	var early := told.size()
	rig.fake.mesh_ok = false
	for i in 400:
		if told.size() < 2:
			await process_frame
	rig.fake.mesh_ok = true
	rig.fake.slow_mesh_frames = 0
	rig.table.build.rollback_to = ""
	await rig.ed.refresh_view()
	say("a picture that is overtaken waits for the newest, and says what that says", early == 0 and told == [false, false])
	say("a frame that is closed at once leaves the whole part on the table", mesh_requests().size() > asked and not frame.is_open() and rig.table.table_copy.mesh == whole)


func cut_short() -> void:
	## The part, cut off at the table's edge since in_view(), is lifted off while a change is on its way. (That it ends at all is a test, too: see sketch_clip.gd `_twins`.)
	frame.reopen(fake.frames.keys()[0])
	await opened()
	var sent: int = fake.calls.size()
	rig.fake.slow_frames = 8
	frame.run.change(frame.run.state.with_gap(3.0))
	rig.table.return_part()
	var first: bool = not frame.is_open() and fake.calls.size() == sent
	await rig.settle(func() -> bool: return fake.calls.size() > sent)
	rig.fake.slow_frames = 0
	await rig.frames(12)
	say("a part that leaves before a change is answered still has it", first and not frame.is_open() and fake.calls.size() == sent + 1 and FrameState.new(fake.frames.values()[0]).gap() == 3.0)
	fake.lines_of = Callable()
