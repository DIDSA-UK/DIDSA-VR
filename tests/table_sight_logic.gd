extends SceneTree
## The numbers behind any size on the design table, without a scene: the box things are cut off at (cut_box.gd), what of a part is near or in it (part_lines.gd), and the
## poses that keep a spot where it is (table_pose.gd). godot --headless --path . --script res://tests/table_sight_logic.gd

const CutBox := preload("res://scripts/design_table/cut_box.gd")
const PartLines := preload("res://scripts/design_table/part_lines.gd")
const TablePose := preload("res://scripts/design_table/table_pose.gd")
const Beam := preload("res://tests/helpers/beam.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Hand := preload("res://tests/helpers/sketch3d_hand.gd")


func say(label: String, ok: bool) -> void:
	print("SMOKE %s: %s" % [label, ok])


func _init() -> void:
	boxes()
	lines()
	poses()
	shake()
	aims()
	var from_origin := State.from_json({"points": [{"id": "p", "x": 100.0, "y": 0.0, "z": 0.0}], "lines": [{"id": "l", "a": State.ORIGIN, "b": "p", "construction": false}]})
	print("SMOKE what is drawn of a 3D sketch has the origin in it when a line starts there, and not otherwise: ", from_origin.drawn_places() == PackedVector3Array([Vector3.ZERO, Vector3(100, 0, 0)])
			and State.from_json({"points": [{"id": "p", "x": 100.0, "y": 0.0, "z": 0.0}], "lines": []}).drawn_places() == PackedVector3Array([Vector3(100, 0, 0)]))
	quit()


func boxes() -> void:
	var box: CutBox = CutBox.make(Transform3D(Basis(Vector3.UP, PI / 4), Vector3(1, 0, 0)), Vector3(0.3, 0.25, 0.2))
	var corner := Vector3(1, 0, 0) + Basis(Vector3.UP, PI / 4) * Vector3(0.29, 0.24, 0.19)
	say("a box that stands at an angle has its corners in it and what is beside them out", box.contains(corner) and not box.contains(corner * 1.05) and box.middle().is_equal_approx(Vector3(1, 0, 0)))
	say("the nearest place in it: itself when it is in, else on its wall", box.nearest(corner) == corner and absf((box.to_box * box.nearest(Vector3(5, 0, 0))).abs().x - 0.3) < 0.001)
	var frame := Transform3D(Basis(Vector3.RIGHT, 0.7).scaled(Vector3.ONE * 0.002), Vector3(0.5, 0.1, 0))
	var in_mm: CutBox = box.seen_from(frame)
	say("seen from a part in mm it is the same box", in_mm.contains(frame.affine_inverse() * corner) and not in_mm.contains(frame.affine_inverse() * (corner * 1.05)) and in_mm.middle().distance_to(frame.affine_inverse() * box.middle()) < 0.01)
	var t: Vector2 = CutBox.make(Transform3D.IDENTITY, Vector3.ONE).span(Vector3(-3, 0, 0), Vector3.RIGHT)
	say("a ray is in it from where it goes in to where it comes out", is_equal_approx(t.x, 2.0) and is_equal_approx(t.y, 4.0))
	var unit := CutBox.make(Transform3D.IDENTITY, Vector3.ONE)
	var miss: Vector2 = unit.span(Vector3(-3, 2, 0), Vector3.RIGHT)
	var behind: Vector2 = unit.span(Vector3(3, 0, 0), Vector3.RIGHT)
	say("...and one that misses it, or has it behind, is never in it", miss.x > miss.y and behind.x > behind.y and unit.span(Vector3.ZERO, Vector3.UP) == Vector2(0, 1))
	say("a piece meets it when it goes through, with both its ends out", unit.meets(Vector3(-2, 0, 0), Vector3(2, 0, 0)) and not unit.meets(Vector3(-2, 0, 0), Vector3(-1.5, 0, 0)) and not unit.meets(Vector3(-2, 2, 0), Vector3(2, 2, 0)))
	say("a box shrunk to less than nothing is its middle", box.grown(-1.0).nearest(Vector3(9, 9, 9)).is_equal_approx(Vector3(1, 0, 0)))


func lines() -> void:
	var part := MeshInstance3D.new()
	Beam.dress(part)
	var pairs := PackedVector3Array()
	var edges: Dictionary = part.get_meta("topology")[Beam.BODY]["edges"]
	for e in edges:
		pairs.append_array(edges[e])
	var beam := PartLines.of(pairs, part.mesh.generate_triangle_mesh())
	var at := func(x: float, y: float, z: float, half: float) -> CutBox: return CutBox.make(Transform3D(Basis.IDENTITY, Vector3(x, y, z)), Vector3.ONE * half)
	say("a box round the beam's end shows it, one beyond the end does not", beam.shows_in(at.call(6000, 0, 0, 30)) and not beam.shows_in(at.call(6100, 0, 0, 30)))
	say("...one on the middle of a face, with no edge in it, does too", beam.shows_in(at.call(3000, 0, 100, 2)))
	say("...and one beside the web, inside the beam's own box but with nothing in it, does not", not beam.shows_in(at.call(3000, 30, 0, 20)))
	var near: Vector3 = beam.nearest(Vector3(3000, 30, 0))
	say("the nearest place on it is on the web", near.distance_to(Vector3(3000, 5, 0)) < 0.01)
	say("...for one beyond its end the end's edge or face", (beam.nearest(Vector3(6500, 0, 0)) as Vector3).distance_to(Vector3(6000, 0, 0)) < 5.1)
	say("a ray through a face passes it, one past an edge within the reach too, and one farther off does not", beam.passes(Vector3(3000, 0, 300), Vector3(3000, 0, 0), 1.0)
			and beam.passes(Vector3(3000, 55, 300), Vector3(3000, 55, 0), 6.0) and not beam.passes(Vector3(3000, 55, 300), Vector3(3000, 55, 0), 4.0))
	var point := PartLines.of(PackedVector3Array([Vector3.ONE, Vector3.ONE]))
	say("one point is a thing too", point.shows_in(at.call(0, 0, 0, 1.5)) and point.nearest(Vector3.ZERO) == Vector3.ONE and point.passes(Vector3(1, 1, -5), Vector3(1, 1, 5), 0.1))
	say("nothing is nowhere", PartLines.of(PackedVector3Array()).nearest(Vector3.ZERO) == null and PartLines.of(PackedVector3Array()).is_empty())
	part.free()


func poses() -> void:
	var rotation := Basis(Vector3(1, 2, 3).normalized(), 0.8)
	var offset := Vector3(0.16, 0.002, 0.0)
	var centre := Vector3(-7.9, 0.2, 0.3)
	var at: Vector3 = centre + rotation * offset * 50.0
	var turned := Basis(Vector3.UP, 1.3) * rotation
	var after := TablePose.centre_about(at, offset, turned, 50.0)
	say("a spot 8 m from the middle stays where it is when the part turns about it", (after + turned * offset * 50.0).distance_to(at) < 1e-5)
	say("...and it is found again from the pose", TablePose.offset_of(at, centre, rotation, 50.0).distance_to(offset) < 1e-6)
	var from := {"centre": centre, "rotation": rotation, "scale": 50.0}
	var to := {"centre": TablePose.centre_about(at + Vector3(0.1, 0, 0), offset, turned, 1.0), "rotation": turned, "scale": 1.0}
	var worst := 0.0
	for i in 21:
		var now := TablePose.between(from, to, offset, i / 20.0)
		var spot: Vector3 = now["centre"] + now["rotation"] * offset * now["scale"]
		worst = maxf(worst, spot.distance_to(at.lerp(at + Vector3(0.1, 0, 0), i / 20.0)))
	say("on the way from one pose to another the spot goes in a straight line", worst < 1e-4)
	say("...from the one to the other, and halfway the size is in between by equal shares", TablePose.between(from, to, offset, 1.0) == to and absf(TablePose.between(from, to, offset, 0.5)["scale"] - sqrt(50.0)) < 0.001)
	var held := TablePose.held_in_zone(Vector3(0.9, 0.2, 0), Vector3(0.8, 0.2, 0), Vector2(0.6, 0.4), 0.05, 0.6)
	say("a spot that is off the slab already is not pulled in when it is pushed, only not let farther out", held.is_equal_approx(Vector3(0.8, 0.2, 0)) and TablePose.held_in_zone(Vector3(0.7, 0.2, 0), Vector3(0.8, 0.2, 0), Vector2(0.6, 0.4), 0.05, 0.6).is_equal_approx(Vector3(0.7, 0.2, 0)))


func shake() -> void:
	## Single precision: a part of 10 m, its end held in the middle of the view, turned a little each frame while the head moves. How far does the end shake?
	var chance := RandomNumberGenerator.new()
	chance.seed = 5
	var spot := Vector3(10000, 60, -40)
	var middle := Vector3(5000, 0, 0)
	var fitted := 0.32 / 10000.0
	var copy := Transform3D(Basis.from_scale(Vector3.ONE * fitted), -middle * fitted)
	var console := Transform3D(Basis(Vector3(1, 0.3, 0).normalized(), 0.4), Vector3(0.4, 1.1, -0.7))
	var at := Vector3(0.05, 0.2, 0.02)
	var found := {}
	for shown in [0.01, 0.05, 0.1, TablePose.LARGEST, 1.0]:
		var worst := 0.0
		for i in 2000:
			var rotation := Basis(Vector3(chance.randfn(), chance.randfn(), chance.randfn()).normalized(), chance.randf() * TAU)
			var pivot := Transform3D(rotation.scaled_local(Vector3.ONE * (shown / fitted)), TablePose.centre_about(at, copy * spot, rotation, shown / fitted))
			var head := Transform3D(Basis(Vector3(chance.randfn(), 1, 0).normalized(), chance.randf()), Vector3(chance.randf(), 1.6, chance.randf())).affine_inverse()
			var drawn := (head * (console * (pivot * copy))) * spot
			worst = maxf(worst, drawn.distance_to(head * (console * at)))
		found[shown] = worst * 1000.0
	print("a part of 10 m, how far its end shakes, in mm, by the metres one mm is shown as: ", found)
	say("at the largest size a part of 10 m shakes by less than a mm", found[TablePose.LARGEST] < 1.0 and found[0.05] < 0.25)


func aims() -> void:
	## A 3D sketch's aim that sees only a box.
	var state := Hand.loose({"a": [0, 0, 0], "b": [1000, 0, 0]}, [["a", "b"]])
	var ray := func(x: float) -> Aim: return Aim.ray([x, 0, 500], [0, 0, -1], [1, 0, 0], [0, 1, 0], 10.0, 0.0)
	var line_at := func(x: float, cut: CutBox) -> bool:
		var aim: Aim = ray.call(x)
		aim.cut = cut
		return Targets.new(state, Targets.Part.new(), aim).on_piece(Callable()) != null
	var point_at := func(x: float, cut: CutBox) -> bool:
		var aim: Aim = ray.call(x)
		aim.cut = cut
		return Targets.new(state, Targets.Part.new(), aim).point() != null
	var near_a := CutBox.make(Transform3D(), Vector3.ONE * 400.0)
	say("a line is caught where it is in the box and not where it is cut off", line_at.call(300.0, near_a) and line_at.call(700.0, null) and not line_at.call(700.0, near_a))
	say("...and so are its ends", point_at.call(0.0, near_a) and point_at.call(1000.0, null) and not point_at.call(1000.0, near_a))
