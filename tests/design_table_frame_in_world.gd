extends "res://tests/design_table_fabrication.gd"
## The open frame at true size in the room (fabrication/frame_in_world.gd), with the fake backend: it stands where the part does and follows each change, a joint and a member
## are pulled on there, what stands before it, the button for it, the section plane and a room, and when the guests of a live session are told.
## godot --headless --path . --script res://tests/design_table_frame_in_world.gd

const Look := preload("res://scripts/design_table/fabrication/look.gd")
const FrameInWorld := preload("res://scripts/design_table/fabrication/frame_in_world.gd")
const ClipLook := preload("res://scripts/clip_look.gd")
const WorldPreview := preload("res://scripts/room/world_preview.gd")
const RoomVolume := preload("res://scripts/room/room_volume.gd")
const RoomRegistry := preload("res://scripts/room/room_registry.gd")

var shown ## frame_in_world.gd


func there(mm: Array) -> Vector3:
	return rig.box.global_transform * Vector3(mm[0], mm[1], mm[2])


func laser_there(mm: Array, off := 0.5) -> void:
	## At a place of the part in the room, from the side on which nothing else stands.
	var at := there(mm)
	await rig.aim(at + (Vector3(0.3, 0.5, 1.0) as Vector3).normalized() * off, at)


func turns_table() -> bool:
	## Whether a squeeze would take the part on the table. (Asked before the hover of this frame has claimed the laser.)
	rig.r.set_meta("ui_hover", false)
	return rig.table.manip.laser_on_part()


func _init() -> void:
	await boot_fake()
	rig.fake.api_features = ["sketch_3d", "fabrications", "sections", "mesh.changed", "cut_list"]
	for p in get_nodes_in_group("grabbable_parts"):
		if p != rig.box:
			p.visible = false
	var beside: Vector3 = rig.box.global_position + Vector3(-1.3, 0.0, 0.0)
	rig.box.global_position = beside # (the table would be in the way)
	await follows()
	await joint_there()
	await member_there()
	await before_it()
	await cuts()
	await preview()
	await guests()
	await switched_off()
	await hidden_part()
	quit()


func follows() -> void:
	frame.store = Store.new()
	rig.table.manager.activate("fabrication")
	await opened()
	var w = frame.section_window
	w.set_page("shs_cold")
	w.pick(frame.catalogue.choice(frame.catalogue.family("shs_cold"), frame.catalogue.family("shs_cold")["sizes"][5]))
	w.use()
	shown = frame.world
	await rig.frames(3)
	say("the frame is in the room where the part is, while the part itself is not drawn there", shown.visible and not rig.box.is_visible_in_tree() and shown.global_transform.is_equal_approx(rig.box.global_transform))
	say("...at true size, not as large as on the table", is_equal_approx(shown.global_basis.get_scale().x, 0.001) and rig.table.table_copy.global_basis.get_scale().x > 0.0011)
	say("...with the rest of the part", shown._rest.mesh == rig.table.table_copy.mesh and shown._rest.is_visible_in_tree())
	await pull_line("ab")
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 1)
	await rig.frames(2)
	var one: AABB = shown._all.mesh.get_aabb()
	await pull_line("bc")
	await pull_line("cd")
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 3)
	await rig.frames(2)
	say("each member taken is there at once", one.size.x < 60.0 and shown._all.mesh.get_aabb().size.x > 100.0 and shown._all.is_visible_in_tree())
	say("...by the meshes of the table: nothing is asked for twice", shown._all.mesh == frame.view._all.mesh and fake.meshed.size() == 3)
	say("...a dot is at each joint", shown.dots._joints.size() == 2)
	var was: Transform3D = rig.box.global_transform
	rig.box.global_transform = was.translated(Vector3(0.2, 0.1, 0.0))
	await rig.frames(2)
	say("it stays with the part when the model is moved", shown.global_transform.is_equal_approx(rig.box.global_transform))
	rig.box.global_transform = was
	rig.ed.undo()
	await settled()
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 2)
	await rig.frames(2)
	say("Undo is seen there", shown._all.mesh == frame.view._all.mesh and shown.dots._joints.size() == 1)
	rig.ed.redo()
	await settled()
	await rig.settle(func() -> bool: return frame.view.bodies.size() == 3)


func joint_there() -> void:
	await laser_there(points["b"])
	say("the laser finds a joint there", frame.pointed.get("joint", []).size() == 2 and frame.points_in_world() and rig.ed.hovering)
	say("...which is not the part on the table, so a squeeze does not turn that", not turns_table())
	await rig.pull()
	await rig.settle(func() -> bool: return frame.models.plates.size() == 3)
	await rig.frames(2)
	say("a pull opens the same choices as on the table", frame.joint != null and options().has("joint:0") and options().has("joint:2") and frame.models.plates.size() == 3)
	var eye: Vector3 = rig.table._camera.global_position
	var row: Transform3D = frame.models.global_transform
	var to_joint := (there(points["b"]) - eye) * Vector3(1, 0, 1)
	say("...their models stand before the eyes, towards the joint", row.origin.distance_to(eye) < 1.0 and row.origin.y < eye.y and ((row.origin - eye) * Vector3(1, 0, 1)).normalized().dot(to_joint.normalized()) > 0.99)
	say("...and face them", (-row.basis.z).dot((eye - row.origin) * Vector3(1, 0, 1)) < 0.0)
	var model: Node3D = frame.models.plates[1]["model"]
	say("...each turned as the part is there", model.global_basis.orthonormalized().is_equal_approx(row.basis * Look.CORNER_TILT * row.basis.inverse() * rig.box.global_basis.orthonormalized()))
	var plate: Node3D = frame.models.plates[1]["node"]
	var at := plate.global_position
	await rig.aim(at + (eye - at).normalized() * 0.3, at)
	say("the laser finds one of them", frame.pointed.get("option", -1) == 1)
	await rig.pull()
	await settled()
	await rig.settle(func() -> bool: return not frame.view._asking)
	await rig.frames(2)
	say("...and a pull makes the corner that way, here and there", fake.feature("frame-1")["joints"][0]["kind"] == "through" and shown._all.mesh == frame.view._all.mesh)
	say("the row stays where it is", frame.models.global_transform.is_equal_approx(row))
	await laser_to(points["c"])
	await rig.pull()
	await rig.settle(func() -> bool: return frame.models.plates.size() == 3 and frame.joint != null)
	await rig.frames(2)
	say("a joint that is opened on the table has its models at the table", frame.models.transform.basis.is_equal_approx(Basis.IDENTITY) and is_equal_approx(frame.models.position.y, Look.ROW_HEIGHT))
	await laser_there(points["b"])
	await rig.pull()
	await rig.frames(3)
	await b()
	say("B goes back to the frame from one in the room, too", frame.joint == null and frame.is_open() and frame._row_at == null)


func member_there() -> void:
	await laser_there(on_line("bc", 0.5))
	say("the laser finds a member there, and a line shows which", frame.pointed.get("member", "") == id_of("bc") and frame.points_in_world() and shown._line.mesh.get_surface_count() > 0)
	await rig.pull()
	await rig.frames(3)
	say("...a pull opens it, and it is lit there", frame.member != null and frame.member.ids == [id_of("bc")] and shown._lit.mesh.get_surface_count() > 0)
	await b()
	await rig.frames(2)
	say("...B closes it", frame.member == null and shown._lit.mesh == null)
	var loose := there(on_line("ef"))
	await rig.aim(loose + Vector3(0.1, 0.3, -1.0).normalized() * 0.4, loose) # (from behind: no member is before it)
	say("a line that is no member is not there", frame.pointed.is_empty() and not rig.ed.hovering)


func before_it() -> void:
	var at := there(points["b"])
	var cyl: MeshInstance3D = get_nodes_in_group("grabbable_parts").filter(func(p: Node) -> bool: return p != rig.box and p.get_meta("occurrence_id", "") == "occ_cyl")[0]
	var was := cyl.global_transform
	var from := at + Vector3(0.3, 0.5, 1.0).normalized() * 0.5
	cyl.visible = true
	cyl.global_position += (at + from) * 0.5 - cyl.global_transform * cyl.mesh.get_aabb().get_center()
	await rig.aim(from, at)
	say("a part that stands before it is in the way", frame.pointed.is_empty())
	cyl.visible = false
	await rig.frames(2)
	say("...and a hidden one is not", frame.pointed.has("joint"))
	cyl.global_transform = was
	# A joint behind a member: the member is what the laser is on.
	var post := there(on_line("cd", 0.5))
	var far := there(points["b"])
	await rig.aim(post + (post - far).normalized() * 0.3, far)
	say("a member goes before a joint far behind it", frame.pointed.get("member", "") == id_of("cd"))
	# From afar the dot is larger: a laser on it, but on a thin member first, that comes from it towards the user.
	for m in shown._members:
		m[3] = 2.0
	var beam := there(on_line("bc", 0.3))
	await rig.aim(beam + Vector3(0.9, 0.2, 0.5).normalized() * 4.0, beam)
	say("a joint some metres away is found beside its own member", frame.pointed.get("joint", []).has(id_of("bc") + ":a"))
	shown._layout = null
	# A room that is open round the joint.
	RoomRegistry.rooms.append(RoomVolume.make(Transform3D(Basis.IDENTITY, at), Vector3.ONE * 0.1))
	await rig.aim(from, at)
	say("what a room cuts away is not found", not frame.pointed.has("joint"))
	RoomRegistry.rooms.clear()
	await rig.frames(2)
	say("...and is again when that is gone", frame.pointed.has("joint"))
	rig.r.set_meta("ui_hover", true)
	frame.hover()
	say("...nor is anything found through a panel", frame.pointed.is_empty())
	rig.r.set_meta("ui_hover", false)
	rig.r.set_meta("ui_hover", false)
	var was_at: Vector3 = rig.box.global_position
	rig.box.global_position -= Vector3(-1.3, 0.0, 0.0)
	at = there(points["b"])
	var slab: Vector3 = rig.table.global_transform * Vector3(0.0, 0.0, rig.table.slab_size.y * 0.3)
	var dir := (at - slab).normalized()
	await rig.aim(slab - dir * 0.2, at)
	say("what the slab hides is not meant", frame.pointed.is_empty() and not shown.under(frame.layout(), slab - dir * 0.2, dir).is_empty())
	# Behind the solid part on the table.
	var middle := rig.table.table_copy.global_transform * (rig.table.table_copy.get_aabb().get_center()) as Vector3
	dir = Vector3(0.0, -0.3, -1.0).normalized()
	rig.box.global_position += middle + dir * 0.35 - there(points["b"])
	await rig.aim(middle - dir * 0.3, middle)
	say("what the part on the table hides is not meant", frame.pointed.is_empty() and not shown.under(frame.layout(), middle - dir * 0.3, dir).is_empty())
	# Past that part, through the frame on the table, with the one in the room behind: the table's part can still be turned.
	var hole: Vector3 = world([side + 40.0, 40.0, 0.0])
	dir = Vector3(0.6, -0.1, -1.0).normalized() # (past the line behind it)
	rig.box.global_position += hole + dir * 0.45 - there(points["b"])
	await rig.aim(hole - dir * 0.3, hole)
	say("the part on the table answers the laser with the frame in the room behind it", frame.points_in_world() and turns_table())
	rig.box.global_position = was_at


func cuts() -> void:
	say("with nothing cut it has its own look", shown._all.material_override is StandardMaterial3D)
	var section = rig.main.session_section_tool()
	section.set_active(true, rig.table._camera)
	await rig.frames(3)
	say("the section plane cuts it, like the parts", ClipLook.is_clip(shown._all.material_override) and (ClipLook.is_clip(shown._rest.material_override) or ClipLook.surfaces_wrapped(shown._rest)))
	section.set_active(false)
	await rig.frames(3)
	say("...and it is as it was after that", shown._all.material_override is StandardMaterial3D and not ClipLook.is_clip(shown._rest.material_override))
	RoomRegistry.rooms.append(null)
	await rig.frames(2)
	say("with a room open it keeps out of that, as the part would", ClipLook.is_clip(shown._all.material_override) and int(shown._all.get_meta(RoomRegistry.META)) == RoomRegistry.slot_of(rig.box))
	RoomRegistry.rooms.clear()
	await rig.frames(2)


func preview() -> void:
	var world_preview = rig.table.world_preview
	world_preview.set_mode(WorldPreview.Mode.PREVIEW)
	await rig.frames(2)
	say("the table's preview of the part does not stand in it", world_preview._proxy != null and not world_preview._proxy.visible)
	world_preview.set_mode(WorldPreview.Mode.GHOST)
	await rig.frames(2)
	say("...the ghost of how it was does", world_preview._proxy.visible)
	world_preview.set_mode(WorldPreview.Mode.HIDDEN)


func guests() -> void:
	var told: Array = []
	var hear := func(parts: Array, _all: bool) -> void: told.append(parts)
	rig.main.session_doc_changed.connect(hear)
	await create_timer(Look.GUESTS_REST_MS / 1000.0 + 0.2).timeout
	await rig.frames(2)
	await laser_to(on_line("bc", 0.5))
	await rig.pull()
	await option("turn:90")
	await create_timer(Look.GUESTS_REST_MS / 1000.0 + 0.3).timeout
	await rig.frames(3)
	say("with no session nobody is told of a frame that is open", told.is_empty())
	rig.main.session.role = "presenter"
	await option("turn:90")
	await rig.frames(3)
	say("guests are not told while the user is at work", told.is_empty())
	await create_timer(Look.GUESTS_REST_MS / 1000.0 + 0.3).timeout
	await rig.frames(3)
	say("...they are when the user rests, once, of the part the copies are in", told == [[rig.owner_id]])
	await create_timer(0.5).timeout
	say("...and not again", told.size() == 1)
	await rig.settle(func() -> bool: return Time.get_ticks_msec() > Look.GUESTS_MOST_MS + 100, 100000)
	frame._untold_since = Time.get_ticks_msec() - Look.GUESTS_MOST_MS
	frame._taken_at = Time.get_ticks_msec()
	await rig.frames(3)
	say("one who works on without a rest is seen now and then", told.size() == 2)
	told.clear()
	await b()
	await option("frame_cancel")
	await option("frame_cancel")
	await shut()
	say("Cancel tells them: what they saw is taken back", not told.is_empty())
	rig.main.session.role = ""
	rig.main.session_doc_changed.disconnect(hear)


func switched_off() -> void:
	say("with the frame closed nothing of it is left in the room", frame.world == null and rig.table.get_node_or_null("FrameInWorld") == null and not rig.table.world_preview.covered)
	rig.table.manager.activate("fabrication")
	await opened()
	shown = frame.world
	await rig.frames(3)
	await pull_line("ab")
	await rig.frames(3)
	say("a second frame is shown again", shown.visible)
	await rig.ed.on_option("frame_in_world")
	await rig.frames(2)
	await laser_there(on_line("ab"))
	say("the button puts it away, and then nothing of it is found", not shown.visible and frame.pointed.is_empty())
	say("...that is remembered", not Store.read().in_world)
	await rig.ed.on_option("frame_in_world")
	await rig.frames(2)
	say("...and brings it back", shown.visible and Store.read().in_world)
	await option("apply")
	await shut()


func hidden_part() -> void:
	rig.table.return_part()
	await rig.frames(12)
	rig.box.visible = false
	rig.table.seat(rig.box)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	frame.reopen(fake.frames.keys()[-1])
	await opened()
	await rig.frames(3)
	say("a part that is hidden in the room stays so", not frame.world.visible)
	await option("apply")
	await shut()
	var eye := Vector3(0, 1.6, 0)
	var near := FrameInWorld.row_before(eye, Vector3(0, 1.0, -0.2), Vector3.FORWARD)
	var above := FrameInWorld.row_before(eye, Vector3(0, 3.0, 0), Vector3(1, -0.2, 0))
	say("the row keeps its distance from a joint that is near", is_equal_approx(near.origin.z, -Look.ROW_NEAREST) and near.origin.y < eye.y)
	say("...and from one overhead it stands where the user looks", above.origin.x > 0.4 and absf(above.origin.z) < 0.001)
