extends SceneTree
## Sketches in the world (scripts/world_sketches.gd, brief G4): a part with only sketches is a part like any other, its lines can be gripped and pointed at, the choice of
## which parts show theirs, and what the design table gives back to the world. Fake backend; the glb is the box and cylinder with lines written into it.
## Run: "$GODOT" --headless --path . --script res://tests/world_sketches.gd  (see tests/README.md); through a real server: tests/e2e_world_sketches.gd

const Rig := preload("res://tests/helpers/table_rig.gd")
const Glb := preload("res://tests/helpers/sketch_glb.gd")
const GroupIndex := preload("res://scripts/group_index.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const Room := preload("res://scripts/room/room.gd")
const Thumbnail := preload("res://scripts/room/room_thumbnail.gd")
const DropCue := preload("res://scripts/room/drop_cue.gd")
const Model := preload("res://scripts/tree/occurrence_tree_model.gd")
const TreeItems := preload("res://scripts/tree/occurrence_tree_items.gd")

const FRAME := [[Vector3(0, 0, 0), Vector3(400, 0, 0), Vector3(400, 300, 0), Vector3(0, 300, 0), Vector3(0, 0, 0)]] ## flat: a box without thickness
const RAIL := [[Vector3(0, 0, 0), Vector3(0, 0, 500)]] ## straight: a box without two of them

var rig: Rig


func say(what: String, ok: bool, note: Variant = "") -> void:
	print("SMOKE %s: %s %s" % [what, ok, note])


func near(a: Vector3, b: Vector3, by := 0.002) -> bool:
	return a.distance_to(b) < by


func part(occurrence: String) -> MeshInstance3D:
	for p in get_nodes_in_group("grabbable_parts"):
		if p.get_meta("occurrence_id", "") == occurrence and not p.is_queued_for_deletion():
			return p
	return null


func lines_of(p: Node) -> MeshInstance3D:
	return p.get_node_or_null("SketchLines")


func showing() -> Array:
	var out := []
	for id in ["occ_box", "occ_cyl", "occ_frame", "occ_rail", "occ_shy"]:
		if lines_of(part(id)) != null:
			out.append(id.trim_prefix("occ_"))
	return out


func file() -> PackedByteArray:
	return Glb.add(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"),
		{"PART_BOX": [Glb.sketch("b1", [[Vector3(0, 0, 400), Vector3(100, 0, 400)]]), Glb.sketch("b2", [[Vector3(0, 0, 900), Vector3(100, 0, 900)]], true)],
			"PART_FRAME": [Glb.sketch("f1", FRAME)], "PART_RAIL": [Glb.sketch("r1", RAIL)], "PART_SHY": [Glb.sketch("s1", RAIL, true)]},
		{"occ_box": "PART_BOX", "occ_frame": "PART_FRAME", "occ_rail": "PART_RAIL", "occ_shy": "PART_SHY"},
		[["occ_frame", "Frame", [600, 0, 0]], ["occ_rail", "Rail", [1300, 0, 0]], ["occ_shy", "Shy", [1600, 0, 0]]])


func _initialize() -> void:
	rig = Rig.new()
	await rig.boot(self, false)
	var main = rig.main
	rig.table.close()
	main._show_model(file(), "", 0.001)
	main.assembly_root.position = Vector3(0, 1, -2)
	await rig.frames(3)
	var frame := part("occ_frame")
	var rail := part("occ_rail")
	var shy := part("occ_shy")
	var box := part("occ_box")
	var at := func(p: Node3D, local: Vector3) -> Vector3: return p.global_transform * local

	# --- in the world
	say("parts without a body are parts of the world", frame != null and rail != null and shy != null and str(frame.name) == "Frame")
	say("...with their lines and no box", frame.mesh.get_surface_count() == 0 and lines_of(frame) != null and lines_of(frame).mesh.get_surface_count() == 1 and frame.get_children().size() == 1)
	say("...and their place and size are their lines'", HiddenBodies.place_of(frame).is_equal_approx(AABB(Vector3.ZERO, Vector3(400, 300, 0))) and HiddenBodies.place_of(rail).size.is_equal_approx(Vector3(0, 0, 500)))
	say("a sketch that is saved hidden does not show, but the part is there", lines_of(shy) == null and HiddenBodies.shows_nothing(shy) and HiddenBodies.box_of(shy).size.is_equal_approx(Vector3(0, 0, 500)))
	var world: AABB = main._two_hand._model_bounds()
	say("the world's bounds count the lines, and not what does not show", is_equal_approx(world.end.x, 1.3) and is_equal_approx(world.size.z, 0.5), world)

	# --- the choice
	var modes = main.view_modes
	say("at first only the parts without a body show their sketches", modes.sketch_choice() == 0 and showing() == ["frame", "rail"], showing())
	modes.set_sketch_choice(WorldSketches.Choice.ALL)
	say("All: the part with a body too, without what is hidden", showing() == ["box", "frame", "rail"] and near(lines_of(box).mesh.get_aabb().end, Vector3(100, 0, 400)), showing())
	say("...and its place stays its body's", HiddenBodies.place_of(box).size.is_equal_approx(Vector3.ONE * 100.0))
	var again: RefCounted = main.app_settings().get_script().new()
	again.load_from_disk()
	say("remembered", main.app_settings().world_sketches == 1 and again.world_sketches == 1)
	modes.set_sketch_choice(WorldSketches.Choice.NONE)
	say("None", showing() == [] and HiddenBodies.shows_nothing(frame) and not HiddenBodies.shows_nothing(box), showing())
	modes.show_sketches_of([frame, box], true)
	say("one part alone counts before the switch", showing() == ["box", "frame"], showing())
	main._show_model(file(), "", 0.001, false, true)
	await rig.frames(2)
	say("...also when the document is read again", showing() == ["box", "frame"], showing())
	main._show_model(file(), "", 0.001)
	main.assembly_root.position = Vector3(0, 1, -2)
	await rig.frames(3)
	say("...but not in another one", showing() == [], showing())
	modes.set_sketch_choice(WorldSketches.Choice.NO_BODY)
	frame = part("occ_frame")
	rail = part("occ_rail")
	shy = part("occ_shy")
	box = part("occ_box")
	var labels := func(nodes: Array) -> Array: return Model.actions_for({"id": "x", "path": ["x"], "kind": "part"}, {"has_nodes": true, "sketches": main._assembly_tree_window.view._sketches_action(nodes) if main._assembly_tree_window.get("view") != null else main._assembly_tree_window._sketches_action(nodes)}).map(func(a) -> String: return a["label"])
	say("a tree row offers it where something is drawn", labels.call([frame]).has("Hide sketches") and labels.call([box]).has("Show sketches") and not labels.call([shy]).has("Show sketches") and not labels.call([part("occ_cyl")]).has("Show sketches"))
	modes.set_mode(2)
	say("in Wireframe the lines are still there", lines_of(frame) != null and lines_of(frame).layers == 1 and lines_of(frame).is_visible_in_tree())
	modes.set_mode(0)

	# --- gripping
	var hand = rig.r
	hand.steadiness = 0
	hand.global_transform = Transform3D(Basis.IDENTITY, at.call(frame, Vector3(200, 0, 0)) + Vector3(0, -0.02, 0.01))
	say("a hand near a line takes the part", hand._find_grab_target() == frame)
	hand.global_position = at.call(frame, Vector3(200, 150, 0))
	say("...but not in the middle of the frame, where there is none", hand._find_grab_target() == null)
	hand.global_position = at.call(frame, Vector3(200, 0, 0)) + Vector3(0, -WorldSketches.GRIP_REACH - 0.005, 0)
	say("...nor beyond its reach", hand._find_grab_target() == null)
	main.assembly_root.scale *= 0.1
	hand.global_position = at.call(frame, Vector3(200, 0, 0)) + Vector3(0, -0.02, 0)
	say("the reach is a size in the world, whatever the model's scale", hand._find_grab_target() == frame)
	main.assembly_root.scale *= 10.0
	hand.global_position = at.call(frame, Vector3(200, 0, 0)) + Vector3(0, -0.02, 0)
	hand._update_grab_hover()
	say("the whole part lights up", WorldSketches.light_of(frame).a == 1.0 and lines_of(frame).get_instance_shader_parameter("light").a == 1.0)
	var was := frame.global_position
	hand._try_grab()
	var held: bool = hand.held_node == frame
	hand.global_position += Vector3(0, 0.3, 0)
	await rig.frames(2)
	hand._try_release()
	say("...and moves by its line", held and near(frame.global_position, was + Vector3(0, 0.3, 0)), frame.global_position - was)
	main.command_stack.undo()
	say("undo puts it back", near(frame.global_position, was))
	modes.set_sketch_choice(WorldSketches.Choice.ALL)
	hand.global_position = at.call(box, Vector3(50, 0, 400)) + Vector3(0, 0.005, 0)
	say("a part with a body is not taken by its lines", hand._find_grab_target() == null, hand._find_grab_target())
	var aim_line: Vector3 = at.call(box, Vector3(50, 0, 400))
	say("...nor by the laser", WorldSketches.under_laser([box], aim_line + Vector3(0, 1, 0), Vector3.DOWN, 5.0).is_empty() and lines_of(box) != null)
	rail.global_position = at.call(box, Vector3(50, 50, 50))
	hand.global_position = at.call(box, Vector3(60, 50, 60))
	say("a hand in a body takes the body, whatever line is near", hand._find_grab_target() == box)
	modes.set_sketch_choice(WorldSketches.Choice.NO_BODY)

	# --- the laser
	hand.laser_select_enabled = true
	hand.parts_enabled = true
	var away := Vector3(0, 0, 1.5)
	await rig.aim(at.call(frame, Vector3(200, 300, 0)) + away + Vector3(0, 0.01, 0), at.call(frame, Vector3(200, 300, 0)) + Vector3(0, 0.01, 0))
	var met: Dictionary = hand._aim_at_part()
	say("the laser takes a line that it passes near", met.get("part") == frame and near(met["point"], at.call(frame, Vector3(200, 300, 0))), met)
	hand._try_select()
	say("...and selects the part, lit", hand.selected_node == frame and WorldSketches.light_of(frame).is_equal_approx(Color(hand.selection_colour(), 1.0)))
	hand._clear_selection()
	hand._update_aim_hover()
	say("...and its light is the laser's when it is let go", WorldSketches.light_of(frame).is_equal_approx(Color(hand._aim_hover_material.albedo_color, 1.0)))
	await rig.aim(at.call(frame, Vector3(200, 150, 0)) + away, at.call(frame, Vector3(200, 150, 0)))
	hand._update_aim_hover()
	say("...but not through the middle, and the light goes out", hand._aim_at_part().is_empty() and WorldSketches.light_of(frame).a == 0.0)
	rail.global_position = at.call(box, Vector3(50, 50, -600))
	await rig.aim(at.call(box, Vector3(50, 50, 100)) + away, at.call(box, Vector3(50, 50, 100)))
	say("a body in front of a line wins", hand._aim_at_part().get("part") == box)
	rail.global_transform = Transform3D(rail.global_transform.basis * Basis(Vector3.UP, PI / 2), at.call(box, Vector3(-150, 50, 98))) # (along X, 2 mm under the face)
	say("...also one just behind its face", hand._aim_at_part().get("part") == box, hand._aim_at_part())
	rail.global_transform = Transform3D(box.global_transform.basis * Basis(Vector3.UP, -0.02), at.call(box, Vector3(54, 50, -100))) # (4 mm beside the beam where it comes out of the face, nearer to it inside)
	say("...but one that runs out of the body is taken where it is in front", hand._aim_at_part().get("part") == rail, hand._aim_at_part())
	rail.global_transform = Transform3D(box.global_transform.basis, rail.global_position)
	rail.global_position = at.call(box, Vector3(50, 50, 300))
	say("a line in front of a body is taken", hand._aim_at_part().get("part") == rail)
	hand._try_shoot_hide()
	say("Hide by pointing", not rail.visible and hand._aim_at_part().get("part") == box)
	main.command_stack.undo()
	say("...and undo", rail.visible and hand._aim_at_part().get("part") == rail)
	var said: Array = []
	hand.tool_message.connect(func(text: String) -> void: said.append(text))
	await rig.aim(at.call(frame, Vector3(200, 0, 0)) + away, at.call(frame, Vector3(200, 0, 0)))
	hand._try_pick_measure_entity()
	hand._try_pick_mate_entity()
	hand._arm_paint()
	say("Measure, Mates and Appearance say that it has no body", said.size() == 3 and said.all(func(t: String) -> bool: return t.contains("Frame has only sketches: there is no body to")), said)
	main.isolate_tree_members([frame], [frame, rail, box], "Frame")
	say("isolate", frame.visible and not rail.visible and not box.visible)
	main.command_stack.undo()

	# --- the rest of what reads a part's shape
	await rig.aim(Vector3(0, 5, 0), Vector3(0, 9, 0)) # (at nothing)
	hand._set_selection(frame, frame.global_position)
	frame.visible = false
	main.hidden_selection.sync()
	var ghost: MeshInstance3D = main.hidden_selection.ghost_of(frame)
	say("hidden and selected: its lines are drawn see-through", ghost != null and ghost.get_child_count() == 1 and (ghost.get_child(0) as MeshInstance3D).mesh != null)
	frame.visible = true
	hand._clear_selection()
	hand._set_selection(shy, shy.global_position)
	main.hidden_selection.sync()
	say("...and a part that shows nothing is found by them", main.hidden_selection.ghost_of(shy) != null and main.hidden_selection.ghost_of(shy).get_child_count() == 1)
	hand._clear_selection()
	main.hidden_selection.sync()
	var cues = preload("res://scripts/tree/occurrence_tree_cues.gd").new()
	root.add_child(cues)
	cues.light([frame])
	var lit: bool = WorldSketches.light_of(frame).a == 1.0
	cues.light([])
	say("the laser on its tree row lights it", lit and WorldSketches.light_of(frame).a == 0.0)
	cues.queue_free()
	say("Frame (the tree's) goes to it", near(TreeItems.bounds_of([frame]).get_center(), at.call(frame, Vector3(200, 150, 0))))
	DropCue.show_on(rail, Color.RED)
	say("the brackets round a line", near(rail.get_node("DropCue").mesh.get_aabb().size, Vector3(0, 0, 500)))
	DropCue.hide_on(rail)
	var holder := Thumbnail.ModelParts.new()
	holder.content_root = main.assembly_root
	holder.parts = [frame, box]
	var copy := Thumbnail.build_copy(holder)
	say("a thumbnail has its lines, and is as big as they are", copy.get_child_count() == 2 and Room.content_bounds(copy).end.x > 999.0, Room.content_bounds(copy))
	copy.free()
	holder.parts = [frame]
	copy = Thumbnail.build_copy(holder)
	say("...with no box round it that is not there", near(Room.content_bounds(copy).size, Vector3(400, 300, 0)), Room.content_bounds(copy))
	copy.free()
	var room := Room.new()
	root.add_child(room)
	var built: bool = room.build(Glb.add(Glb.alone("X", []), {"PART_FRAME": [Glb.sketch("f1", FRAME)]}, {"o": "PART_FRAME"}, [["o", "Frame", [0, 0, 0]]]), Transform3D(Basis.IDENTITY, Vector3(0, 1.5, 3)), Vector3.ONE, "X", "X")
	room.set_interactive(true)
	say("a room with only a sketch in it fits it", built and room.parts.size() == 1 and is_equal_approx(room.content_root.scale.x, Room.fit_scale(AABB(Vector3.ZERO, Vector3(400, 300, 0)), Vector3.ONE)), room.content_root.scale.x)
	room.set_interactive(false)
	room.queue_free()
	var bodies: int = main.swap_placed_parts([frame, box, part("occ_cyl")], file())
	say("an observer's parts each take their own shape", bodies == 3 and box.mesh != part("occ_cyl").mesh and box.mesh.get_surface_count() > 0 and frame.mesh.get_surface_count() == 0 and lines_of(frame) != null)
	var copies := Glb.json_of(file())
	for i in 2: # two copies a pattern made: neither has an occurrence id
		copies["nodes"][i]["extras"]["occurrence_id"] = ""
		copies["nodes"][i]["extras"]["instance_path"] = "seed%d#pattern:p:1" % i
	var own := [box.get_meta("occurrence_id"), box.get_meta("instance_path", "")]
	box.set_meta("occurrence_id", "")
	box.set_meta("instance_path", "seed0#pattern:p:1")
	var shape: AABB = box.mesh.get_aabb()
	main.swap_placed_parts([box], Glb.with_json(file(), copies))
	say("...a pattern's copies too", box.mesh.get_aabb().is_equal_approx(shape))
	box.set_meta("occurrence_id", own[0])
	box.set_meta("instance_path", own[1])
	var bare := Glb.json_of(file())
	bare["extras"] = {}
	main.swap_placed_parts([frame], Glb.with_json(file(), bare))
	say("...and one whose last sketch went or was hidden shows nothing", lines_of(frame) == null and frame.mesh.get_surface_count() == 0)
	main.swap_placed_parts([frame], file())
	hand.global_transform = Transform3D(Basis.IDENTITY, Vector3(0, 1.4, 1.0))

	# --- a sub-assembly with a sketch of its own
	for one in [[frame, ["occ_frame"]], [box, ["occ_frame", "occ_box"]]]:
		one[0].set_meta("group_path", one[1])
		one[0].set_meta("group_parts", one[1])
		one[0].set_meta("group_names", one[1])
		one[0].set_meta("group_root", "root")
	var gone := MeshInstance3D.new()
	var some := [frame, box, rail, gone]
	gone.free() # (a part can go while the rows are fetched)
	GroupIndex._mark_heads(some)
	hand._clear_selection()
	hand._select_part(frame, frame.global_position)
	say("a sub-assembly is selected whole by a line of its own", hand.selected_parts().size() == 2 and hand.selected_parts().has(box))
	main.select_tree_members(["occ_frame"], [frame, box], "Sub")
	main.select_tree_members(["occ_frame"], [frame, box], "Sub")
	say("...and from its row", hand.selected_parts().size() == 2)
	hand._arm_crumb()
	say("...and the trigger held on it can choose a wider one", not hand._crumb_press.is_empty())
	hand._close_crumb()
	hand._clear_selection()
	hand._begin_plain_hold(frame)
	say("...gripped whole with the dead zone off", hand._held_group != null and hand._held_group.members.size() == 2)
	hand._try_release()
	hand._begin_latch(frame)
	say("...and gripped whole", hand._held_group != null and hand._held_group.members.size() == 2)
	hand._try_release()
	for node in [frame, box]:
		GroupIndex._clear(node)

	await on_the_table()
	quit()


func on_the_table() -> void:
	var main = rig.main
	var table = rig.table
	var fake = rig.fake
	var frame := part("occ_frame")
	var twin: MeshInstance3D = frame
	fake.occurrences = {"root": [{"id": "occ_box", "resolved_part_id": "PART_BOX"}, {"id": "occ_cyl", "resolved_part_id": "PART_CYL"}, {"id": "occ_frame", "resolved_part_id": "PART_FRAME"},
		{"id": "occ_new", "resolved_part_id": "PART_NEW"}, {"id": "occ_new2", "resolved_part_id": "PART_NEW"}]}
	var drawn := [Glb.sketch("n1", FRAME)]
	var rows := [{"id": "n1", "type": "sketch", "sketch_id": "sk1", "locked": false, "produces": "none"}]
	fake.feature_rows = {"PART_BOX": [], "PART_FRAME": [{"id": "f1", "type": "sketch", "sketch_id": "skf", "locked": false, "produces": "none"}], "PART_NEW": []}
	fake.mesh_bytes = Glb.alone("PART_NEW", [])
	fake.api_features = ["sketch_3d", "glb.sketches"]
	await rig.ed.load_server_features()
	table.open()
	var fresh := func() -> MeshInstance3D:
		var node: MeshInstance3D = main.add_blank_part("root", "occ_new", Transform3D(Basis.IDENTITY, Vector3(0, 900, 0)))
		table.seat(node)
		await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and table.build.loaded_part == "PART_NEW")
		return node

	# --- a part with only sketches goes up and comes back
	table.seat(frame)
	table.return_to_arena()
	say("on the table and back at once: it is not discarded", is_instance_valid(frame) and frame.visible and table.seated == null and lines_of(frame) != null)
	var pose := frame.global_transform
	table.seat(frame)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and table.build.loaded_part == "PART_FRAME")
	say("on the table it is as big as its lines", table.is_blank() and table.part_box().size.is_equal_approx(Vector3(400, 300, 0)) and not frame.visible)
	table.return_to_arena()
	say("...and back where it was", frame.visible and frame.global_transform.is_equal_approx(pose) and lines_of(frame) != null and table.status().contains("back where it came from"), table.status())

	# --- a new part
	var node: MeshInstance3D = await fresh.call()
	table.return_to_arena()
	await rig.frames(2)
	say("a new part with nothing drawn is discarded, as before", not is_instance_valid(node) and table.status().contains("discarded"), table.status())
	node = await fresh.call()
	fake.feature_rows["PART_NEW"] = rows
	fake.mesh_bytes = Glb.alone("PART_NEW", drawn)
	await table.build.reload()
	rig.ed._rest_version += 1 # (as after leaving a sketch)
	table.pivot.position = Vector3(table.slab_size.x * 2.0, 0.3, 0.0)
	var put: Vector3 = table.pivot.global_position
	table.send_to_arena(put)
	say("with something drawn it goes to the arena without a question", table.seated == null and is_instance_valid(node) and node.visible and node.mesh.get_surface_count() == 0, table.status())
	say("...its middle where the part was let go, as it hung there", near(node.global_position, put), node.global_position - put)
	await rig.settle(func() -> bool: return lines_of(node) != null)
	say("...and its lines come", lines_of(node) != null and HiddenBodies.place_of(node).size.is_equal_approx(Vector3(400, 300, 0)))
	twin = main.add_blank_part("root", "occ_new2", Transform3D.IDENTITY)
	fake.mesh_bytes = Glb.alone("PART_NEW", [])
	await rig.ed.show_sketches_in_world("PART_NEW", node)
	say("only points or construction lines: it is kept, and the table says that nothing shows", is_instance_valid(node) and lines_of(node) == null and table.status().contains("nothing of it shows"), table.status())
	rig.ed.sketch_changed()
	say("a sketch that was left is read again for the world, rebuilt or not", rig.ed._rest_version != rig.ed._world_version)
	fake.mesh_bytes = Glb.alone("PART_NEW", drawn)
	await rig.ed.show_sketches_in_world("PART_NEW", node)

	# --- the first body, and the last one gone
	var with_body := Glb.json_of(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"))
	with_body["nodes"] = [with_body["nodes"][0]]
	with_body["nodes"][0]["extras"] = {"owner_part_id": "PART_NEW", "occurrence_id": "", "instance_path": "", "part_id": "PART_NEW"}
	with_body["scenes"][0]["nodes"] = [0]
	with_body["extras"] = {"sketches": {"PART_NEW": [Glb.sketch("n1", FRAME, true)]}}
	var solid := Glb.with_json(FileAccess.get_file_as_bytes("res://tests/fixtures/topology_box_cylinder.glb"), with_body)
	table.seat(node)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and table.build.loaded_part == "PART_NEW")
	fake.mesh_bytes = solid
	await rig.ed.refresh_geometry()
	say("the first body takes the lines' place, in every copy", not node.get_meta("blank") and node.mesh.get_surface_count() > 0 and twin.mesh == node.mesh and lines_of(twin) == null and not table.is_blank())
	fake.mesh_bytes = Glb.alone("PART_NEW", drawn)
	await rig.ed.refresh_geometry()
	say("the last body gone, a sketch left: the lines stand in for it", node.get_meta("blank") and node.mesh.get_surface_count() == 0 and lines_of(twin) != null and table.is_blank() and table.part_box().size.is_equal_approx(Vector3(400, 300, 0)))
	fake.mesh_bytes = Glb.alone("PART_NEW", [Glb.sketch("n1", FRAME, true)])
	await table.build.set_hidden(["n1"])
	await rig.settle(func() -> bool: return lines_of(twin) == null)
	say("the eye on the table hides it in the world", lines_of(twin) == null and HiddenBodies.shows_nothing(twin))
	fake.feature_rows["PART_NEW"] = []
	fake.mesh_bytes = Glb.alone("PART_NEW", [])
	await rig.ed.refresh_geometry()
	await table.build.reload()
	say("its last sketch deleted: a copy in the world does not become a box", twin.mesh.get_surface_count() == 0 and node.mesh.get_surface_count() > 0)
	table.return_to_arena()
	await rig.frames(2)
	say("its last sketch deleted: nothing is drawn, so it is discarded", not is_instance_valid(node) and table.status().contains("discarded"), table.status())
