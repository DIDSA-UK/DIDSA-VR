extends RefCounted
## What of the part on the design table is in view. A part larger than the table is cut off at a box over the slab (sketch_clip.gd draws it so), and everything that
## a hand or the stick does goes by what is left in view, not by the part's middle, which may be metres away. An open 2D sketch keeps its own window as the box.
##
##   sync()                  each frame: cut or not, and where the box is
##   large                   the part does not fit over the slab: it is cut, only slides, and leaves by To arena
##   focus()                 the spot of the part that is turned about and pushed and pulled, in its own mm
##   shift_into_view()       how far to move the part, after letting go, so that something of it is in view: nothing at all as long as something is
##   meets(from, way)        whether the laser is on what is in view

const CutBox := preload("res://scripts/design_table/cut_box.gd")
const PartLines := preload("res://scripts/design_table/part_lines.gd")
const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const SketchView := preload("res://scripts/design_table/sketch_view.gd")
const TablePose := preload("res://scripts/design_table/table_pose.gd")
const TableSeat := preload("res://scripts/design_table/table_seat.gd")
const SketchMath := preload("res://scripts/design_table/sketch_math.gd")

const FITS_AGAIN := 0.95 ## a part that was cut is whole again when it is this much of the box: without the gap it would go to and fro at the limit
const SOFT := 0.03 ## metres before the walls of the box over which a cut lights up
const BACK_IN := 0.05 ## metres: a part that was let go out of view comes this far into the box
const LASER_NEAR := 0.03 ## metres: the laser is on the part when it passes this near one of its edges
const FULL := 0.8 ## how much of the box Fit fills
const ROUND_A_POINT := 0.02 ## Fit on one point shows this much of the whole each way round it...
const ROUND_THE_ONLY := 10.0 ## ...and this many mm when there is nothing but the point

var large := false
var astray := false ## the part's middle may be off the slab without a hand having carried it there: a sketch was open, or it was large. Letting go of it brings it back then

var _table
var _part: PartLines = null
var _part_key := []
var _drawn: PartLines = null ## the open 3D sketch's lines, or a bare part's sketches
var _drawn_key := []
var _box_key := []
var _box := AABB()


func setup(table) -> void:
	_table = table


# The boxes.

func slab_box() -> CutBox:
	## Over the slab: its footprint, up to `view_height`. In the world.
	var half := Vector3(_table.slab_size.x, _table.view_height, _table.slab_size.y) * 0.5
	return CutBox.make((_table.global_transform as Transform3D).orthonormalized() * Transform3D(Basis.IDENTITY, Vector3(0.0, half.y, 0.0)), half)


func box() -> CutBox:
	## What is looked through now: the window of an open 2D sketch, or the box over the slab.
	var clip = _table.editor.clip
	return clip.box if _table.editing_sketch() and clip.active and clip.box != null else slab_box()


func sync() -> void:
	if _table.table_copy == null:
		large = false
		astray = false
		return
	if not _table.manip.carry_outside: # (a part that is on its way off the table is not cut in the hand)
		large = _is_large()
	if large or _table.sketch_open():
		astray = true
	elif over_slab():
		astray = false
	var editor = _table.editor
	if _table.editing_sketch():
		return # (table_editor.gd keeps the window's box)
	if large:
		editor.clip.begin(_table.table_copy, _table._main.view_modes)
		editor.clip.update_box(slab_box(), SOFT)
	else:
		editor.clip.end()


func over_slab() -> bool:
	return TableSeat.in_drop_zone(_table.pivot.position, _table.slab_size, _table.drop_floor, _table.drop_ceiling)


func bring_back() -> void:
	## Something of the part comes into view if nothing is, and the middle of a part that fits over the slab.
	if large or _table.sketch_open():
		_table.move_by(shift_into_view())
	elif not over_slab():
		var at: Vector3 = _table.pivot.position
		_table.move_by(TablePose.clamp_to_zone(at, _table.slab_size, _table.manip.MIN_HEIGHT, _table.drop_ceiling) - at)


func _is_large() -> bool:
	## Whether the part, as it is turned, is larger than the box over the slab. A part at its fitted size never is, however small the slab was made.
	var size := _across(content_box().size)
	var most := Vector3(_table.slab_size.x, _table.view_height, _table.slab_size.y).max(Vector3.ONE * 2.0 * _table.fit_radius) * (FITS_AGAIN if large else 1.0001)
	return size.x > most.x or size.y > most.y or size.z > most.z


func _across(size_mm: Vector3) -> Vector3:
	## How much room a box of the part takes along the table's axes, in metres.
	var b: Basis = _table.pivot.basis * _table.table_copy.basis
	return b.x.abs() * size_mm.x + b.y.abs() * size_mm.y + b.z.abs() * size_mm.z


func content_box() -> AABB:
	## All there is to show, in the part's mm: the part, an open 3D sketch or frame, and the closed sketches of a part that has nothing else, or that a frame is made on.
	var editor = _table.editor
	var state = editor.sketch3d.session.drawing.state if editor.sketch3d.is_open() else null
	var bare: bool = _table.is_blank()
	var on_sketches: bool = bare or editor.frame.is_open()
	var rest = editor.rest_sketches_3d if on_sketches and is_instance_valid(editor.rest_sketches_3d) else null
	var curves = editor.rest_sketches if on_sketches and is_instance_valid(editor.rest_sketches) else null
	var key := _content_key(state, rest, curves)
	if key != _box_key:
		_box_key = key
		_box = key[0]
		var more := AABB()
		var any := false
		for places in [PackedVector3Array() if state == null else (state.drawn_places() as PackedVector3Array),
				PackedVector3Array() if rest == null else rest.places(), PackedVector3Array() if curves == null else curves.places()]:
			for p in places:
				more = more.expand(p) if any else AABB(p, Vector3.ZERO)
				any = true
		if any:
			_box = more if bare else _box.merge(more)
		var frame: Variant = editor.frame.drawn_box()
		if frame != null:
			_box = frame if bare and not any else _box.merge(frame)
	return _box


func _content_key(state, rest, curves) -> Array:
	## Changes when what is drawn besides an open 2D sketch does.
	return [_table.part_box(), _table.editor.frame.drawn_box(), _table.editor.frame.drawn_edges().size(), state, 0 if rest == null else rest.built, 0 if curves == null else curves.get_instance_id(), 0 if curves == null else curves.built]


# What there is, in the part's mm.

func part_lines() -> PartLines:
	var copy: MeshInstance3D = _table.table_copy
	var nothing: bool = _table.is_blank() or _table._view_empty or copy.mesh == null
	var key := [nothing, copy.mesh]
	if _part == null or key != _part_key:
		_part_key = key
		_part = PartLines.of(PackedVector3Array()) if nothing else PartLines.of(_edges_of(copy), copy.mesh.generate_triangle_mesh())
	return _part


static func _edges_of(copy: MeshInstance3D) -> PackedVector3Array:
	var pairs := PackedVector3Array()
	var topology: Dictionary = copy.get_meta("topology", {})
	for body in topology:
		var edges: Dictionary = (topology[body] as Dictionary).get("edges", {})
		for i in edges:
			pairs.append_array(edges[i])
	if pairs.is_empty(): # a mesh that came without its edges: the corners of its box, so that there is something to go by beside its faces
		for i in 12:
			pairs.append_array(_box_edge(copy.get_aabb(), i))
	return pairs


static func _box_edge(of: AABB, i: int) -> PackedVector3Array:
	var k := i / 4
	var a := of.position
	a[(k + 1) % 3] += of.size[(k + 1) % 3] * float(i % 2)
	a[(k + 2) % 3] += of.size[(k + 2) % 3] * float(i / 2 % 2)
	var b := a
	b[k] += of.size[k]
	return PackedVector3Array([a, b])


func _sketch_lines() -> PartLines:
	var session = _table.editor.session
	var key: Array = _box_key
	if session == null:
		content_box()
		key = _box_key
	else: # (it changes in place while it is drawn)
		key = [session, session.text_outlines.size(), session.text_drawn]
		for kind in ["points", "lines", "circles", "arcs", "ellipses", "ellipse_arcs", "splines", "texts"]:
			key.append((session.get(kind) as Dictionary).hash())
	if _drawn == null or _drawn_key != key:
		_drawn_key = key.duplicate()
		_drawn = PartLines.of(_sketch_pairs())
	return _drawn


func _sketch_pairs() -> PackedVector3Array:
	## The open sketch: its lines and points. For a part that has nothing but closed sketches, those; while a frame is open, its members and the sketches it is made on.
	var out := PackedVector3Array()
	var editor = _table.editor
	if editor.session != null:
		var plane: Dictionary = editor.session.plane
		for id in editor.session.points:
			var at := SketchMath.from_sheet(editor.session.points[id], plane)
			out.append_array([at, at])
		out.append_array(_shape_pairs(editor.session))
	elif editor.sketch3d.is_open():
		var state = editor.sketch3d.session.drawing.state
		for l in state.lines:
			var ends: Array = state.ends_of(l)
			if not ends.is_empty():
				out.append_array([G.vec(ends[0]), G.vec(ends[1])])
		for at in state.drawn_places():
			out.append_array([at, at])
	elif _table.is_blank() or editor.frame.is_open():
		out.append_array(editor.frame.drawn_edges()) # (never `out =`: that is the view's own list, not a copy)
		if is_instance_valid(editor.rest_sketches_3d):
			out.append_array(editor.rest_sketches_3d.places())
		if is_instance_valid(editor.rest_sketches):
			out.append_array(editor.rest_sketches.places())
	return out


static func _shape_pairs(session) -> PackedVector3Array:
	## The lines and curves of an open 2D sketch.
	var out := PackedVector3Array()
	for way in SketchView.outlines(session):
		for i in range(1, way.size()):
			out.append_array([SketchMath.from_sheet(way[i - 1], session.plane), SketchMath.from_sheet(way[i], session.plane)])
	return out


func _on_sheet(pairs: PackedVector3Array) -> PackedVector3Array:
	## The part's edges as the open 2D sketch shows them: straight onto its plane.
	var n: Vector3 = _table.editor.session.plane["n"]
	var o: Vector3 = _table.editor.session.plane["origin"]
	var out := pairs.duplicate()
	for i in out.size():
		out[i] -= n * n.dot(out[i] - o)
	return out


func _things() -> Array:
	## What can be in view, what counts most first.
	var part := part_lines()
	var out := [_sketch_lines(), part]
	if _table.editing_sketch():
		out[1] = PartLines.of(_on_sheet(part.ends), part.rays)
	if out.all(func(l: PartLines) -> bool: return l.is_empty()):
		out.append(PartLines.of(PackedVector3Array([Vector3.ZERO, Vector3.ZERO]))) # nothing is drawn yet: the origin
	return out.filter(func(l: PartLines) -> bool: return not l.is_empty())


# What the hands go by.

func middle() -> Vector3:
	return (_table.table_copy.transform as Transform3D).affine_inverse().origin


func focus(through: CutBox = null) -> Vector3:
	## The part's own middle as long as that is over the slab, else the spot nearest to the middle of the box: on the open sketch, if that is in view.
	## `through`: seen through another box than the one of now.
	var at := middle()
	var copy: Transform3D = _table.table_copy.global_transform
	var seen: CutBox = (box() if through == null else through).seen_from(copy)
	if not (large or _table.sketch_open()) or seen.contains(at):
		return at
	var to: Vector3 = seen.middle()
	var best := at
	var gap := INF
	for thing in _things():
		var near: Variant = thing.nearest(to)
		if near == null:
			continue
		if seen.contains(near):
			return near
		if to.distance_to(near) < gap:
			best = near
			gap = to.distance_to(near)
	return best


func opening_spot() -> Vector3:
	## The spot that a 2D sketch is opened at while the part is larger than the table, on its plane: of what is in view, or of the sketch's own drawing when none of
	## that is.
	var session = _table.editor.session
	var over := slab_box() # (the sketch has its window already, but not yet its place)
	var at := focus(over)
	var drawn := PartLines.of(_shape_pairs(session))
	if not drawn.is_empty():
		var seen := over.seen_from(_table.table_copy.global_transform)
		var near: Variant = drawn.nearest(seen.middle())
		if near != null:
			at = near
	return _on_sheet(PackedVector3Array([at]))[0]


func shift_into_view() -> Vector3:
	## In the console's frame. Zero while anything of the part or its sketch is in view.
	var copy: Transform3D = _table.table_copy.global_transform
	var seen := box().seen_from(copy)
	var things := _things()
	if things.any(func(l: PartLines) -> bool: return l.shows_in(seen)):
		return Vector3.ZERO
	var best: Variant = null
	for thing in things:
		var near: Variant = thing.nearest(seen.middle())
		if near != null and (best == null or seen.middle().distance_to(near) < seen.middle().distance_to(best)):
			best = near
	if best == null:
		return Vector3.ZERO
	if _table.editing_sketch():
		best = _on_sheet(PackedVector3Array([best]))[0]
	var from: Vector3 = copy * (best as Vector3)
	var shift: Vector3 = _table.global_transform.basis.inverse() * (box().grown(-BACK_IN).nearest(from) - from)
	if _table.sketch_locked():
		shift -= _table.window_anchor_normal * _table.window_anchor_normal.dot(shift) # (the part only slides along the sketch)
	return shift


func meets(from: Vector3, way: Vector3) -> bool:
	## Whether a ray in the world comes to something of the part in view.
	var t := box().span(from, way)
	if t.x > t.y:
		return false
	var to_mm: Transform3D = _table.table_copy.global_transform.affine_inverse()
	var a := to_mm * (from + way * t.x)
	var b := to_mm * (from + way * t.y)
	var near: float = LASER_NEAR / _table.effective_scale()
	return part_lines().passes(a, b, near) or _sketch_lines().passes(a, b, near)


func in_view(at: Vector3) -> Vector3:
	## Where a line that starts at a place of the part (in the world) starts: there, or where that is cut off at the wall of the box.
	return box().nearest(at) if large else at


func reaches(at: Vector3, by: float) -> bool:
	## Whether a hand is at what is in view.
	return box().grown(by).contains(at)


# Fit.

func fit_pose(around: AABB) -> Dictionary:
	## The pose, as the part is turned now, in which a box of it (mm) fills most of the box over the slab, round the height a part floats at.
	if around.get_longest_axis_size() < 0.01: # one point: with something round it
		var whole := content_box().size.length()
		around = around.grow(whole * ROUND_A_POINT if whole > 0.01 else ROUND_THE_ONLY)
	var rotation: Basis = _table.pivot.basis.orthonormalized()
	var size: Vector3 = _across(around.size) / _table.user_scale
	var room := Vector3(_table.slab_size.x, 2.0 * minf(_table.hover_height, _table.view_height - _table.hover_height), _table.slab_size.y) * FULL
	var limits: Vector2 = _table.scale_limits()
	var scale := clampf(minf(minf(room.x / maxf(size.x, 1e-9), room.y / maxf(size.y, 1e-9)), room.z / maxf(size.z, 1e-9)), limits.x, limits.y)
	var offset: Vector3 = _table.table_copy.transform * around.get_center()
	return {"centre": Vector3(0.0, _table.hover_height, 0.0) - rotation * offset * scale, "rotation": rotation, "scale": scale}
