extends SceneTree
## Any size on the design table (scripts/design_table/table_sight.gd, cut_box.gd, sketch_clip.gd): a beam of 6 m with a sketch at its end is zoomed to 50 times there, let
## go of, turned with the stick, slid, let go of again, with no sketch, a 2D and a 3D sketch open; what is cut off is not picked; Reset, Fit and To arena; and a part that
## fits is as it was. Fake backend. godot --headless --path . --script res://tests/table_zoom.gd

const Rig := preload("res://tests/helpers/table_rig.gd")
const Glb := preload("res://tests/helpers/sketch_glb.gd")
const Beam := preload("res://tests/helpers/beam.gd")
const CutBox := preload("res://scripts/design_table/cut_box.gd")
const SketchClip := preload("res://scripts/design_table/sketch_clip.gd")
const FakeSketch := preload("res://tests/helpers/fake_sketch3d.gd")
const AsPicks := preload("res://scripts/design_table/sketch3d/as_picks.gd")
const SketchPicks := preload("res://scripts/design_table/sketch_picks.gd")
const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const LaserPick := preload("res://scripts/laser_pick.gd")
const OWN_SETTINGS := "user://settings_table_zoom_test.cfg"
const END := Vector3(6000, 0, 0)

var rig: Rig
var table
var ed
var l: XRController3D


func say(label: String, ok: bool) -> void:
	print("SMOKE %s: %s" % [label, ok])


func world(mm: Vector3) -> Vector3:
	return table.table_copy.global_transform * mm


func seen(mm: Vector3) -> bool:
	return table.sight.box().contains(world(mm))


func hands(left: Vector3, right: Vector3, n := 20) -> void:
	l.global_position = left
	rig.r.global_position = right
	await rig.frames(n)


func grip(hand: XRController3D, on: bool) -> void:
	if on:
		hand.button_pressed.emit("grip_click")
	else:
		hand.button_released.emit("grip_click")
	await rig.frames(1)


func zoom_at(mm: Vector3, times: float) -> void:
	## Two hands round a place of the part, spread again and again until it is `times` its fitted size.
	var across: Vector3 = table.global_transform.basis.x.normalized()
	rig.r.global_basis = Basis.looking_at(Vector3.UP) # (the laser is off the part and off the deck)
	for i in 20:
		var by := minf(times / table.user_scale, 3.0)
		if by < 1.02:
			break
		var at := world(mm)
		await hands(at - across * 0.06, at + across * 0.06, 2)
		await grip(l, true)
		await grip(rig.r, true)
		await hands(at - across * 0.06 * by, at + across * 0.06 * by)
		await grip(rig.r, false)
		await grip(l, false)
		await rig.frames(8)


func away() -> void:
	## Both hands off the table, the laser up.
	rig.r.global_transform = Transform3D(Basis.looking_at(Vector3.UP, Vector3.BACK), Vector3(1.5, 1.6, 1.5))
	l.global_position = Vector3(-1.5, 1.2, 1.5)
	await rig.frames(2)


func round_trip(what: String, spot: Vector3) -> void:
	## Zoomed in at `spot`: let go, the stick, a slide, and let go again.
	say("%s: the beam is 50 times its fitted size and cut off, and the spot between the hands is still in view" % what, absf(table.user_scale / 50.0 - 1.0) < 0.05 and table.editor.clip.active and seen(spot))
	await away()
	var before := world(spot)
	await rig.frames(40)
	say("%s: letting go moved nothing" % what, world(spot).distance_to(before) < 0.0005 and table.seated != null)

	var turned: Basis = table.pivot.basis.orthonormalized()
	var about: Vector3 = table.sight.focus()
	var about_at := world(about)
	for i in 60:
		table.manip.drive_input(Vector2(0.8, 0.5), false, false, 1.0 / 60.0)
	table.manip.drive_input(Vector2.ZERO, false, false, 1.0 / 60.0)
	if not table.sketch_locked():
		say("%s: the stick turns it about a spot that is in view, which stays where it is to 0.1 mm" % what, not table.pivot.basis.orthonormalized().is_equal_approx(turned) and seen(about) and world(about).distance_to(about_at) < 0.0001)
	say("%s: the end is still in view" % what, seen(spot))
	await rig.frames(3)

	var hold: Vector3 = table.sight.box().nearest(world(spot))
	l.global_position = hold
	await rig.frames(1)
	var scale: float = table.user_scale
	await grip(l, true)
	say("%s: a hand takes hold of what is in view, far from the part's middle" % what, table.manip.grip_count() == 1 and hold.distance_to(table.pivot.global_position) > 2.0)
	before = world(spot)
	l.global_position = hold + table.global_transform.basis.x * 0.08
	await rig.frames(20)
	var slid := world(spot) - before
	say("%s: it slides with the hand, and only slides" % what, absf(slid.length() - 0.08) < 0.004 and is_equal_approx(table.user_scale, scale) and not table.manip.carry_outside)
	before = world(spot)
	await grip(l, false)
	await rig.frames(40)
	say("%s: let go again: it stays there" % what, world(spot).distance_to(before) < 0.0005 and seen(spot))

	l.global_position = hold
	await grip(l, true)
	l.global_position = hold + table.global_transform.basis.x * 3.0
	await rig.frames(40)
	var gone: bool = not seen(spot)
	await grip(l, false)
	await rig.frames(60)
	say("%s: let go where nothing of it is in view, it comes back just far enough, and is not sent away" % what, gone and table.seated != null and table.sight.shift_into_view() == Vector3.ZERO and is_equal_approx(table.user_scale, scale))
	await away()


func _init() -> void:
	OS.set_environment("DIDSA_SETTINGS_PATH", OWN_SETTINGS) # (not the size another test left the table in)
	DirAccess.remove_absolute(ProjectSettings.globalize_path(OWN_SETTINGS))
	rig = Rig.new()
	await rig.boot(self, false)
	table = rig.table
	ed = rig.ed
	l = rig.main.get_node("XROrigin3D/LeftController")
	rig.fake.track_rows = true
	rig.fake.api_features = ["sketch_3d"]
	await ed.load_server_features()
	Beam.dress(rig.box)
	table.seat(rig.box)
	await rig.settle(func() -> bool: return ed.state == "pick_plane")
	await away()

	# as it was, while it fits
	var fitted: Transform3D = table.pivot.transform
	say("at its fitted size the beam is whole: no cut, no box on it, and its own materials", not table.sight.large and not ed.clip.active and not table.table_copy.has_meta(SketchClip.META) and not table.table_copy.has_meta(CutBox.META) and table.table_copy.get_surface_override_material(0) == null)
	say("...and it is turned about its own middle", table.sight.focus().is_equal_approx(table.part_box().get_center()))
	say("Fit is there without a sketch", table.ui.fit_button().visible and not table.ui.fit_button().disabled)

	# no sketch open
	await zoom_at(END, 50.0)
	say("the part's middle is metres away", table.pivot.global_position.distance_to(table.global_position) > 2.0)
	await round_trip("no sketch", END)
	await picking()
	await sizes()
	await turned_while_held()
	await made_longer()

	table.reset_pose()
	await rig.frames(60)
	say("Reset brings the fitted size and place back, whole again", table.pivot.transform.is_equal_approx(fitted) and not ed.clip.active and not table.table_copy.has_meta(SketchClip.META) and table.table_copy.get_surface_override_material(0) == null)

	# a 2D sketch on the beam's end
	await ed.begin_sketch({"face": {"body_id": Beam.BODY, "index": Beam.END_FACE}})
	await rig.frames(60)
	table.manager.activate("rectangle")
	await ed.session.tap({"uv": Vector2(-20, -10), "id": ""})
	await ed.session.tap({"uv": Vector2(20, 10), "id": ""})
	table.manager.deactivate()
	await zoom_at(END, 50.0)
	await round_trip("a 2D sketch", END)
	table.fit_sketch()
	await rig.frames(60)
	say("Fit fills the window with the 2D sketch", table.user_scale > 50.0 and seen(END))
	await on_a_rim()
	ed.end_sketch()
	say("closing the 2D sketch leaves no frame uncut: the box over the slab takes over at once", ed.clip.active and ed.clip.box.half.is_equal_approx(table.sight.slab_box().half))
	await rig.frames(3)
	table.reset_pose()
	await rig.frames(60)

	# opened while the beam is large
	await zoom_at(END, 50.0)
	await away()
	await ed.begin_sketch({"face": {"body_id": Beam.BODY, "index": Beam.END_FACE}})
	await rig.frames(60)
	say("a 2D sketch opened on the beam's end while it is large has that end in its window", table.sight.large and table.sight.shift_into_view() == Vector3.ZERO and table.sight.part_lines().shows_in(table.sight.box().seen_from(table.table_copy.global_transform)))
	say("...and in the middle of it what was looked at", world(END).distance_to(table.to_global(table.window_anchor)) < 0.07)
	ed.end_sketch()
	await rig.frames(3)
	table.reset_pose()
	await rig.frames(60)

	# a 3D sketch at the beam's end
	await sketch_3d()
	await slid_while_sketching()

	# To arena from a large size
	await away()
	await zoom_at(END, 50.0)
	await away()
	say("a part that is far larger than the table goes back by To arena", table.sight.large)
	table.return_part()
	await rig.frames(3)
	say("...and is whole and where it was", table.seated == null and rig.box.visible and not ed.clip.active)
	quit()


func laser(from: Vector3, to: Vector3) -> void:
	await rig.aim(from, to)


func picking() -> void:
	## What is cut off is not there for the laser.
	var up: Vector3 = table.global_transform.basis.y
	var box: CutBox = table.sight.slab_box()
	table.fit_sketch() # the whole beam again
	await rig.frames(60)
	say("Fit with no sketch and nothing selected fits the whole part", not table.sight.large and table.pivot.position.length() < 0.5)
	await zoom_at(END, 50.0)
	await away()
	# Along the beam from beyond its near end: the first of it that the laser meets is cut off, and what it takes is in the box.
	var inside := world(END - Vector3(60, 0, 0))
	await laser(inside + up * 0.9, inside)
	var hit: Dictionary = ed._copy_ray(rig.r.global_position, -rig.r.global_basis.z)
	say("the laser takes the beam where it is in view", not hit.is_empty() and box.contains(hit["point"]) and not ed._hover_face.is_empty() and ed.hovering)
	var off := world(END - Vector3(1500, 0, 0))
	await laser(off + up * 0.9, off)
	say("...and nothing where it is cut off", not box.contains(off) and ed._copy_ray(rig.r.global_position, -rig.r.global_basis.z).is_empty() and ed._hover_face.is_empty() and not table.manip.laser_on_part())
	var spot := END + Vector3(-80, 30, -88) # on the lower flange, seen from above and along the beam: through the upper flange where that is cut off
	var from := world(spot + Vector3(-200, 0, 260))
	await laser(from, world(spot))
	hit = ed._copy_ray(rig.r.global_position, -rig.r.global_basis.z)
	var whole: Dictionary = root.world_3d.direct_space_state.intersect_ray(PhysicsRayQueryParameters3D.create(from, world(spot), table.TABLE_LAYER))
	say("what is cut off does not stop the laser on its way to what is in view", seen(spot) and not hit.is_empty() and hit["point"].distance_to(world(spot)) < 0.002 and not box.contains(whole["position"]))

	hit = LaserPick.ray_in(root.world_3d, box, world(END - Vector3(1500, 0, 0)), table.table_copy.global_basis.x.normalized(), 60.0, table.TABLE_LAYER)
	say("the laser that looks into the cut end takes the inside of the far wall", not hit.is_empty() and hit["point"].distance_to(world(END)) < 0.002)

	# The laser that picks in the world, with a part of the arena under the beam's far end, and then under what is in view.
	var arena: MeshInstance3D
	for p in get_nodes_in_group("grabbable_parts"):
		if p != rig.box:
			arena = p
	var before := arena.global_transform
	var pick := func(at: Vector3) -> Dictionary: return LaserPick.ray(root.world_3d, at + Vector3.UP * 1.5, Vector3.DOWN, 4.0, func(part: Node3D) -> int: return LaserPick.HIT if part.is_in_group("grabbable_parts") else LaserPick.BLOCK)
	for place in [[off, true], [inside, false]]:
		arena.global_position += place[0] + Vector3.DOWN * 0.9 - arena.global_transform * arena.get_aabb().get_center()
		await rig.frames(2)
		var found: Dictionary = pick.call(place[0])
		say("the world's laser goes on through what is cut off to the part behind it" if place[1] else "...and stops at what is in view", (found.get("part") == arena) == place[1])
	# From above and along the beam again: first the upper flange, cut off there, then the lower one. A part, and the line of one, just before and just behind that.
	var there := (world(spot) - from).normalized()
	var drawn: MeshInstance3D = rig.main.add_blank_part("root", "occ_line", Transform3D.IDENTITY)
	rig.main.show_sketches([drawn], Glb.alone("PART_LINE", [Glb.sketch("s", [[Vector3(-20, 0, 0), Vector3(20, 0, 0)]])]))
	var target := func(part: Node3D) -> int: return LaserPick.HIT if part.is_in_group("grabbable_parts") else LaserPick.BLOCK
	for by in [0.3, -0.05]:
		var place: Vector3 = world(spot) + there * by
		drawn.global_position = place
		await rig.frames(2)
		var line: Dictionary = LaserPick.ray_or_line(root.world_3d, [drawn], from, there, 4.0, target)
		say("what is in view of a beam that the laser first meets where it is cut off shields a line behind it" if by > 0.0 else "...and not one before it", (line.get("part") == drawn) == (by < 0.0))
	drawn.free()
	arena.global_position += world(spot) + there * 0.3 - arena.global_transform * arena.get_aabb().get_center()
	await rig.frames(2)
	say("...and a part behind it", LaserPick.ray(root.world_3d, from, there, 4.0, target).is_empty())
	arena.global_transform = before


func turned_while_held() -> void:
	## The stick turns the beam while a hand moves it slowly: it does both.
	var tracker := XRControllerTracker.new()
	tracker.name = "right_hand"
	XRServer.add_tracker(tracker)
	l.global_position = table.sight.box().nearest(world(END))
	await rig.frames(1)
	await grip(l, true)
	tracker.set_input("primary", Vector2(0.8, 0.0))
	await rig.frames(2)
	var from := world(table.manip._turning.get("spot", END))
	var turned: Basis = table.pivot.basis.orthonormalized()
	for i in 100:
		l.global_position += table.global_transform.basis.x.normalized() * 0.0005
		await rig.frames(1)
	var by := (world(table.manip._turning.get("spot", END)) - from).dot(table.global_transform.basis.x.normalized())
	say("a hand moves the beam slowly while the stick turns it", not table.manip._turning.is_empty() and by > 0.03 and by < 0.06 and not table.pivot.basis.orthonormalized().is_equal_approx(turned))
	tracker.set_input("primary", Vector2.ZERO)
	await grip(l, false)
	await rig.frames(30)
	XRServer.remove_tracker(tracker)
	await away()
	table.reset_pose()
	await rig.frames(60)
	await zoom_at(END, 50.0)
	await away()


func made_longer() -> void:
	## A feature that makes the beam longer, while it is looked at closely.
	var spot := END - Vector3(40, 0, 0)
	var at := world(spot)
	var mm: float = table.effective_scale()
	Beam.dress(rig.box, 7000.0)
	table.sync_copy_from_seated()
	say("a feature that makes the beam 1 m longer moves nothing of it, and leaves it as large as it was", absf(table.part_box().size.x - 7000.0) < 1.0 and world(spot).distance_to(at) < 0.001 and absf(table.effective_scale() / mm - 1.0) < 1e-4)
	UiFeedback.reduce_motion = false
	table.fit_sketch() # (on its way to the whole beam when that is made again)
	await rig.frames(3)
	var under_way: bool = table.sight.large and table._orient_tween.is_running()
	Beam.dress(rig.box)
	table.sync_copy_from_seated()
	while table._orient_tween.is_running():
		await rig.frames(1)
	UiFeedback.reduce_motion = true
	await rig.frames(3)
	say("a Fit that is under way when the beam is made again is carried on with", under_way and not table.sight.large and absf(table.effective_scale() * 7000.0 - 0.8 * 0.6) < 0.001)
	await zoom_at(END, 50.0)
	await away()
	Beam.dress(rig.box, 100.0)
	table.sync_copy_from_seated()
	await rig.frames(60)
	say("a beam that gets short comes back into view", table.seated != null and table.sight.shift_into_view() == Vector3.ZERO and table.sight.part_lines().shows_in(table.sight.box().seen_from(table.table_copy.global_transform)))
	Beam.dress(rig.box)
	table.sync_copy_from_seated()
	table.reset_pose()
	await rig.frames(60)


func on_a_rim() -> void:
	## Only the rim of a circle is in the window, between the sketch's points.
	table.manager.activate("circle")
	await ed.session.tap({"uv": Vector2(0, 300), "id": ""})
	await ed.session.tap({"uv": Vector2(100, 300), "id": ""})
	table.manager.deactivate()
	await rig.frames(2)
	var plane: Dictionary = ed.session.plane
	var rim: Vector3 = plane["origin"] + plane["x"] * (100.0 * cos(1.0)) + plane["y"] * (300.0 + 100.0 * sin(1.0))
	table.move_by(table.global_transform.basis.inverse() * (table.to_global(table.window_anchor) - world(rim)))
	await rig.frames(60)
	say("the rim of a circle in the window is something in view: letting go moves nothing", ed.session.circles.size() == 1 and seen(rim) and table.sight.shift_into_view() == Vector3.ZERO and not ed.session.points.values().any(func(uv: Vector2) -> bool: return seen(plane["origin"] + plane["x"] * uv.x + plane["y"] * uv.y)))


func slid_while_sketching() -> void:
	## A part that fits, slid half off the slab with a 3D sketch open.
	table.reset_pose()
	await rig.frames(60)
	await ed.sketch3d.reopen("S")
	table.move_by(Vector3(0.40, 0, 0))
	await rig.frames(60)
	var off: bool = absf(table.pivot.position.x) > 0.35
	await ed.sketch3d.exit()
	await rig.frames(60)
	say("(a part that fits stays off the slab when the sketch is closed)", off and not table.sight.large and absf(table.pivot.position.x) > 0.35)
	l.global_position = table.pivot.global_position
	await rig.frames(1)
	await grip(l, true)
	await rig.frames(3)
	var leaving: bool = table.manip.carry_outside
	await grip(l, false)
	await rig.frames(60)
	say("a hand that takes it and lets go brings it back over the slab, and does not send it away", not leaving and table.seated != null and absf(table.pivot.position.x) <= 0.3001)
	await grip(l, true)
	l.global_position = table.pivot.global_position
	await grip(l, false)
	l.global_position = table.pivot.global_position
	await rig.frames(1)
	await grip(l, true)
	l.global_position += table.global_transform.basis.x.normalized() * 0.8
	await rig.frames(30)
	say("...and carried off from there it leaves as ever", table.manip.carry_outside)
	l.global_position -= table.global_transform.basis.x.normalized() * 0.8
	await rig.frames(30)
	await grip(l, false)
	await away()


func sizes() -> void:
	## What is drawn beside the part keeps its size.
	table.fit_sketch()
	await rig.frames(60)
	var limits: Vector2 = table.scale_limits()
	var wrong := []
	for scale in [limits.x, 1.0, 50.0, limits.y]:
		var middle: Vector3 = table.table_copy.transform * END
		table.apply_pose(Vector3(0, table.hover_height, 0) - table.pivot.basis.orthonormalized() * middle * scale, table.pivot.basis.orthonormalized(), scale)
		await rig.frames(4)
		var mm: float = table.effective_scale()
		if not (ed.markers.side * mm <= 0.61 and ed.markers.side * mm >= 0.19):
			wrong.append(["squares", scale, ed.markers.side * mm])
		var label: Label3D = ed.markers._quads["XY"].get_child(0)
		if absf(label.pixel_size * label.global_basis.get_scale().x - 0.0004) > 0.00001:
			wrong.append(["names", scale])
		var ball: MeshInstance3D = ed.origin_axes._meshes["origin"]
		if absf(ball.global_basis.get_scale().x * (ball.mesh as SphereMesh).radius - 0.0009 * 2.4) > 0.00001:
			wrong.append(["ball", scale])
	print("SMOKE from the smallest size to the largest the planes' squares, the names and the axes keep a size one can use: %s %s" % [wrong.is_empty(), "" if wrong.is_empty() else str(wrong)])
	say("...and the planes' squares come along to where the part is looked at", world(ed.markers._centres["XY"]).distance_to(table.sight.slab_box().middle()) < 0.5)
	table.reset_pose()
	await rig.frames(60)
	await zoom_at(END, 50.0)
	await away()
	var was = ed.rest_sketches
	var closed := SketchPicks.new()
	table.table_copy.add_child(closed)
	ed.rest_sketches = closed
	closed.curves = [{"sketch_feature_id": "A", "points": PackedVector3Array([Vector3.ZERO, END])}]
	closed.sketches = {"A": {"included": true}}
	closed._redraw()
	await rig.frames(2)
	var made: int = closed.built
	ed._scale_fitted = table.effective_scale() / 2.0
	ed._fit_to_view()
	var tubes := closed.find_children("*", "MeshInstance3D", true, false).filter(func(n: Node) -> bool: return n.mesh != null and not n.is_queued_for_deletion())
	say("a sketch's lines that are made again for a new size are cut before they are drawn", closed.built == made + 1 and not tubes.is_empty() and tubes.all(func(n: MeshInstance3D) -> bool: return n.material_override is ShaderMaterial))
	ed.rest_sketches = was
	closed.free()


func sketch_3d() -> void:
	var ts = ed.sketch3d
	var state := State.from_json({"points": [{"id": "p", "x": 6000.0, "y": 0.0, "z": 0.0}, {"id": "q", "x": 6030.0, "y": 0.0, "z": 0.0}, {"id": "far", "x": 3000.0, "y": 0.0, "z": 0.0}],
		"lines": [{"id": "pq", "a": "p", "b": "q", "construction": false}, {"id": "pf", "a": "p", "b": "far", "construction": false}]})
	rig.fake.sketches_3d["S"] = FakeSketch.new(state)
	rig.fake.feature_rows["PART_BOX"].append({"id": "S", "type": "sketch_3d", "locked": false, "produces": "none"})
	await table.build.reload()
	await ts.reopen("S")
	await rig.frames(3)
	say("(a 3D sketch is open)", ts.is_open())
	await zoom_at(END, 50.0)
	await round_trip("a 3D sketch", END)
	table.reset_pose()
	await rig.frames(60)
	await zoom_at(END, 50.0)
	await away()
	ts._set_selecting(true)
	var camera: Vector3 = table._camera.global_position
	var near := world(END + Vector3(20, 0, 0))
	await laser(near + (camera - near).normalized() * 0.4, near)
	say("the laser takes the 3D sketch's line where it is in view", ts.pointed == "pq")
	var cut := END - Vector3(2000, 0, 0)
	await laser(world(cut) + (camera - near).normalized() * 0.4, world(cut))
	say("...and not where it is cut off", not seen(cut) and not ts._pointing)
	await laser(world(END + Vector3(5, 0, 0)) + Vector3.UP * 0.02, world(cut))
	say("...nor its point that is metres away, straight ahead of the laser", ts.pointed != "far")
	table.fit_sketch()
	await rig.frames(60)
	say("Fit shows all of the 3D sketch", seen(END + Vector3(30, 0, 0)) and seen(Vector3(3000, 0, 0)))
	await ts.exit()
	await rig.frames(3)
	table.reset_pose()
	await rig.frames(60)

	# closed: its lines and points for the other tools
	await zoom_at(END, 50.0)
	await away()
	var at_rest = ed.rest_sketches_3d
	var line_at := func(mm: Vector3) -> String: return ed._line_3d_under_laser(world(mm) + Vector3.UP * 0.4, Vector3.DOWN).get("entity_id", "")
	var point_at := func(mm: Vector3) -> String: return AsPicks.nearest_point(at_rest.points, table.table_copy, world(mm) + Vector3.UP * 0.4, Vector3.DOWN, 0.02).get("key", "")
	say("a closed 3D sketch's line is picked where it is in view", line_at.call(END + Vector3(20, 0, 0)) == "pq")
	say("...and not where it is cut off, whole or not", not seen(cut) and line_at.call(cut) == "")
	say("...and so are its points", point_at.call(END) == "point3d:S:p" and not seen(Vector3(3000, 0, 0)) and point_at.call(Vector3(3000, 0, 0)) == "")
	table.reset_pose()
	await rig.frames(60)
	say("...which are all there again when the part is whole", line_at.call(cut) == "pf" and point_at.call(Vector3(3000, 0, 0)) == "point3d:S:far")
