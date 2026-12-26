extends Node3D
## An open 3D sketch as it is seen on the table: a child of the part's copy, in the sketch's mm. A few meshes, each made again only when what is in it changes: the
## sketch itself, the light on what is selected or to blame, and what goes with the hand (the line the next pull makes, the lines along the axes, a drag).
## What to draw is told by table_sketch.gd; the look of it is the 2D sketch's (sketch_view.gd), with the axes' own colours for the lines that run along them.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const SketchClip := preload("res://scripts/design_table/sketch_clip.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const Rules := preload("res://scripts/design_table/sketch3d/proposal.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Kept := preload("res://scripts/design_table/sketch3d/kept.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")
const Notes := preload("res://scripts/design_table/sketch3d/notes.gd")
const Strokes := preload("res://scripts/design_table/sketch3d/strokes.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
const View2D := preload("res://scripts/design_table/sketch_view.gd")
const SketchMath := preload("res://scripts/design_table/sketch_math.gd")

const INK := View2D.OBJECT_COLOUR
const SNAP := Color(0.45, 1.0, 0.6) ## the 2D sketch's snap green: what the next pull goes to

var tokens: Resource
var mm := 0.001 ## metres for one mm of the sketch, as it is shown now
var built := {"sketch": 0, "marks": 0, "live": 0, "notes": 0} ## how often each was made (the tests read it)

var _sketch: MeshInstance3D
var _marks: MeshInstance3D
var _live: MeshInstance3D
var _guides: MeshInstance3D ## the thin lines of the sizes that are not along a line of the sketch
var _sheet: MeshInstance3D
var _sheet_material: ShaderMaterial
var _labels: Node3D
var _pool: Array = [] ## the notes' labels
var _notes: Array = [] ## the Notes that are shown, in the order of `_pool`
var _measure: Label3D
var _off: Label3D
var _axes: Array = []
var _says: Label3D
var _keeps: Label3D
var _bent := {}
var _bent_for: State = null


func setup(with_tokens: Resource) -> void:
	tokens = with_tokens
	name = "Sketch3D"
	_marks = Strokes.node("Marks", Strokes.material(true, 1, -Feel.LIFT))
	_sketch = Strokes.node("Lines", Strokes.material(true, 3))
	_live = Strokes.node("Next", Strokes.material(true, 5, Feel.LIFT))
	_guides = Strokes.node("Guides", Strokes.material(false, 2))
	for node in [_marks, _guides, _sketch, _live]:
		add_child(node)
	_sheet = MeshInstance3D.new()
	_sheet.name = "Sheet"
	_sheet.mesh = QuadMesh.new()
	_sheet.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_sheet_material = ShaderMaterial.new()
	_sheet_material.shader = preload("res://shaders/sketch_grid.gdshader")
	_sheet_material.render_priority = 0
	_sheet.material_override = _sheet_material
	_sheet.visible = false
	add_child(_sheet)
	_labels = Node3D.new()
	_labels.name = "Labels"
	add_child(_labels)
	_measure = _label("Measure", Feel.SIZE_FONT, View2D.DIM_COLOUR)
	_off = _label("OffPlane", Feel.MARK_FONT, SNAP)
	_says = _label("Says", Feel.SAYS_FONT, INK)
	_keeps = _label("Keeps", Feel.KEEPS_FONT, View2D.CONSTRAINT_GLYPH_COLOUR)
	for words in [_says, _keeps]:
		words.set_meta(SketchClip.WHOLE, true) # (the words at the hand)
	for k in 3:
		_axes.append(_label("Axis" + G.AXIS_NAMES[k], Feel.MARK_FONT, axis_colour(k)))
		_axes[k].text = G.AXIS_NAMES[k]


static func axis_colour(k: int, alpha := 1.0) -> Color:
	var c: Color = View2D.AXIS_COLOURS[G.AXIS_KEYS[k]]
	return Color(c, alpha)


func _label(called: String, font: int, colour: Color) -> Label3D:
	var l := Label3D.new()
	l.name = called
	l.font_size = font
	l.pixel_size = Feel.LABEL_PIXEL
	l.modulate = colour
	l.outline_size = 12
	l.outline_modulate = Color(0.02, 0.04, 0.08, 0.95)
	l.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	l.no_depth_test = true
	l.render_priority = 8
	l.outline_render_priority = 7
	l.visible = false
	l.scale = Vector3.ONE / mm
	_labels.add_child(l)
	return l


func fit(metres_per_mm: float) -> bool:
	## The part is shown at another scale: text and the sheet keep their size. True when it changed.
	if is_equal_approx(metres_per_mm, mm) or metres_per_mm <= 0.0:
		return false
	mm = metres_per_mm
	for l in _labels.get_children():
		l.scale = Vector3.ONE / mm
	return true


# The sketch.

func _lines_of(state: State) -> Dictionary:
	## line id -> its places, for those that end in a bend.
	if _bent_for != state:
		_bent_for = state
		_bent = {} if state.bends.is_empty() else Bends.bent_lines(state, Bends.round_corners(state))
	return _bent


func _way_of(state: State, l: Dictionary) -> Array:
	var bent := _lines_of(state)
	return (bent[l["id"]] if bent.has(l["id"]) else state.ends_of(l)).map(G.vec)


static func line_colour(state: State, l: Dictionary) -> Color:
	var ends := state.ends_of(l)
	var k := -1 if ends.is_empty() else G.axis_of(G.sub(ends[1], ends[0]))
	if k >= 0:
		return axis_colour(k)
	return View2D.CONSTRUCTION_COLOUR if l.get("construction", false) else INK


func _draw_state(into: Strokes, state: State, held: Dictionary, only := Callable()) -> void:
	for l in state.lines:
		if state.ends_of(l).is_empty() or only.is_valid() and not (only.call(l["a"]) or only.call(l["b"])):
			continue
		var helper: bool = l.get("construction", false)
		into.path(_way_of(state, l), line_colour(state, l), Feel.CONSTRUCTION_WIDTH if helper else Feel.LINE_WIDTH, Feel.DASH if helper else 0.0)
	for p in state.points:
		if not only.is_valid() or only.call(p["id"]):
			into.disc(G.vec(state.place_of(p["id"])), View2D.FULL_COLOUR if held.has(p["id"]) else INK, Feel.POINT_RADIUS)


func show_sketch(state: State, held: Dictionary, without: Dictionary = {}) -> void:
	## `held`: the points that nothing can move any more. `without`: the points that go with the hand now (a drag): `show_live` draws those, and their lines.
	var s := Strokes.new()
	var stays := Callable()
	if not without.is_empty():
		state = state.with({
			"lines": state.lines.filter(func(l: Dictionary) -> bool: return not without.has(l["a"]) and not without.has(l["b"])),
			"points": state.points,
		})
		stays = func(id: String) -> bool: return not without.has(id)
	_draw_state(s, state, held, stays)
	s.disc(Vector3.ZERO, View2D.ORIGIN_COLOUR, Feel.ORIGIN_RADIUS)
	s.put_in(_sketch)
	built["sketch"] += 1


func show_marks(state: State, selected: Array, pointed: String, blamed: Array, of_part: Array = []) -> void:
	## A light round what is selected, pointed at or to blame, and round what a relation or a size among them is about. `of_part`: things of the part that are
	## lit too, each as [Targets.Caught, colour].
	var s := Strokes.new()
	var lit := {} # id -> colour; the last one counts
	for one in [[[pointed] if pointed != "" else [], tokens.accent, 0.35], [selected, tokens.warn, 0.55], [blamed, View2D.FAILED_COLOUR, 0.6]]:
		for id in one[0]:
			for about in _about(state, id):
				lit[about] = Color(one[1], one[2])
	for id in lit:
		var l: Variant = state.line(id)
		if l != null and not state.ends_of(l).is_empty():
			s.path(_way_of(state, l), lit[id], Feel.GLOW_WIDTH)
		elif state.place_of(id) != null:
			s.disc(G.vec(state.place_of(id)), lit[id], Feel.RING_RADIUS)
	for one in of_part:
		draw_of_part(s, one[0], one[1])
	s.put_in(_marks)
	built["marks"] += 1


static func draw_of_part(s: Strokes, caught: Targets.Caught, colour: Color) -> void:
	## What the hand is on of the part: a ring on a corner, a middle or a centre, a straight edge, or the borders of a flat face. Nothing for what is of the sketch.
	if caught.part_point != null:
		s.ring(G.vec(caught.at), colour, Feel.RING_RADIUS)
	elif caught.piece != null and caught.piece.edge != null:
		s.line(G.vec(caught.piece.a), G.vec(caught.piece.b), colour, Feel.PART_WIDTH)
	elif caught.face != null and caught.face.has("borders"):
		var borders: PackedVector3Array = caught.face["borders"]
		for i in range(0, borders.size() - 1, 2):
			s.line(borders[i], borders[i + 1], colour, Feel.PART_WIDTH)


static func _about(state: State, id: String) -> Array:
	var one: Variant = state.relation(id)
	if one == null:
		one = state.size(id)
	if one == null:
		return [id]
	var points: Array = one["points"] if one.get("points") is Array else []
	var out: Array = points + (one["lines"] if one.get("lines") is Array else [])
	if points.size() == 2:
		var l: Variant = state.line_between(points[0], points[1])
		if l != null:
			out.append(l["id"])
	return out


# What goes with the hand.

func show_live(drawing: Drawing, look: RefCounted, aim: Aim, warned: Array = []) -> void:
	## The next line, from where, and what it goes to. `look`: of the session. `warned`: the places the server has a remark about.
	var s := Strokes.new()
	var base: Variant = drawing.base()
	_draw_sheet(drawing)
	_draw_rails(s, drawing, base)
	for w in drawing.walked():
		s.line(G.vec(w[0]), G.vec(w[1]), Color(INK, 0.7), Feel.THIN_WIDTH, Feel.DOT)
	for making in drawing.making() + ([] if look == null else [look.preview]):
		_draw_preview(s, making)
	for at in warned:
		s.ring(G.vec(at), View2D.FAILED_COLOUR, Feel.RING_RADIUS)
	_measure.visible = false
	_off.visible = false
	if base != null:
		s.ring(G.vec(base), tokens.accent, Feel.RING_RADIUS * 0.8)
	var next: Variant = null if look == null else look.proposal
	if next is Rules.Proposal:
		_draw_next(s, drawing, next, base, aim)
	elif next is Rules.Mirror:
		s.ring(G.vec(next.at), SNAP, Feel.RING_RADIUS)
	s.put_in(_live)
	built["live"] += 1


func show_picked(face: Variant) -> void:
	## While a plane to draw on is picked: the flat face the hand is on (as in part_shapes.gd), or null.
	clear_live()
	if face != null:
		var s := Strokes.new()
		draw_of_part(s, Targets.Caught.of(face["at"], "face", face), SNAP)
		s.put_in(_live)
	built["live"] += 1


func show_drag(state: State, moving: Dictionary, held: Dictionary) -> void:
	## The points that go with the hand, and their lines.
	var s := Strokes.new()
	_draw_state(s, state, held, func(id: String) -> bool: return moving.has(id))
	s.put_in(_live)
	built["live"] += 1


func clear_live() -> void:
	_live.visible = false
	_sheet.visible = false
	_measure.visible = false
	_off.visible = false
	for l in _axes:
		l.visible = false


func _draw_preview(s: Strokes, preview: RefCounted) -> void:
	for l in preview.lines:
		var k := G.axis_of(G.sub(l[1], l[0]))
		s.line(G.vec(l[0]), G.vec(l[1]), INK if k < 0 else axis_colour(k), Feel.PREVIEW_WIDTH, Feel.DASH)
	for p in preview.points:
		s.disc(G.vec(p), tokens.warn, Feel.POINT_RADIUS)


func _draw_next(s: Strokes, drawing: Drawing, next: Rules.Proposal, base: Variant, aim: Aim) -> void:
	var end := G.vec(next.end)
	var colour := INK if next.axis < 0 else axis_colour(next.axis)
	if base != null and not G.same(base, next.end):
		s.line(G.vec(base), end, colour, Feel.PREVIEW_WIDTH if next.over_line == "" else Feel.THIN_WIDTH, Feel.DASH)
		_put(_measure, G.vec(base).lerp(end, Feel.NEXT_LABEL_AT), measure(drawing, next), -2.0 * Feel.LABEL_OFF) # (under the line: the words at the hand are over it)
	elif base == null and not is_nan(next.from_end):
		_put(_measure, end, "%s from the end" % G.plain_number(next.from_end, 2), Feel.LABEL_OFF)
	s.disc(end, colour, Feel.POINT_RADIUS)
	# What it goes to or is level with.
	var rings := {}
	if next.end_id != "" or next.caught != null:
		rings[end] = true
	if next.caught != null:
		draw_of_part(s, next.caught, Color(SNAP, 0.8))
	if next.off_point != null:
		rings[G.vec(next.off_point)] = true
	for h in next.holds:
		if h != null and h["point"] != drawing.start_id() and h["point"] != Kept.NEW_POINT and drawing.state.place_of(h["point"]) != null:
			rings[G.vec(drawing.state.place_of(h["point"]))] = true
	for at in rings:
		s.ring(at, SNAP, Feel.RING_RADIUS)
		if not at.is_equal_approx(end):
			s.line(at, end, Color(SNAP, 0.8), Feel.THIN_WIDTH, Feel.DOT)
	# A tip that is not where the point would go: a thread to there, and how far a plane is.
	if aim != null and aim.is_tip and aim.gap(next.end) > Aim.STILL:
		s.line(G.vec(aim.origin), end, Color(SNAP, 0.8), Feel.THIN_WIDTH, Feel.DOT)
		if drawing.plane != null:
			var off := absf(drawing.plane.height_of(aim.origin, drawing.plane_at()))
			if off > Aim.STEP * aim.at0:
				_put(_off, (G.vec(aim.origin) + end) / 2.0, "%s off the plane" % G.plain_number(G.round_to(off, G.nice_step(off / 50.0))), 0.0)


static func measure(drawing: Drawing, next: Rules.Proposal) -> String:
	## "600", or on a plane also its angle, or across and up.
	if drawing.plane == null or is_nan(next.across) or is_nan(next.up):
		return G.plain_number(next.length, 2)
	if drawing.across_up():
		return "%s across, %s up" % [G.plain_number(absf(next.across), 2), G.plain_number(absf(next.up), 2)]
	return G.plain_number(next.length, 2) + ("" if is_nan(next.angle) else ", %s°" % G.plain_number(next.angle))


func _draw_rails(s: Strokes, drawing: Drawing, base: Variant) -> void:
	## The ways a line goes: along the axes, or along the two directions of the plane.
	var long := Feel.RAIL / mm
	for l in _axes:
		l.visible = false
	if base == null:
		return
	var ways := []
	if drawing.plane != null:
		for way in [drawing.plane.across, drawing.plane.up]:
			ways.append([way, G.axis_of(way, 1e-6), 0.7])
	else:
		for k in 3:
			ways.append([G.axis_vector(k), k, 0.7 if drawing.lock < 0 else (0.98 if drawing.lock == k else 0.15)])
	for way in ways:
		var k: int = way[1]
		var colour: Color = Color(INK, way[2]) if k < 0 else axis_colour(k, way[2])
		var from := G.vec(G.along(base, way[0], -long))
		var to := G.vec(G.along(base, way[0], long))
		s.line(from, to, colour, Feel.THIN_WIDTH * (1.7 if drawing.lock == k and k >= 0 else 1.0), Feel.DOT)
		if k >= 0:
			_put(_axes[k], to, G.AXIS_NAMES[k], Feel.LABEL_OFF)
			_axes[k].modulate.a = clampf(way[2] * 1.3, 0.3, 1.0)


func _draw_sheet(drawing: Drawing) -> void:
	_sheet.visible = drawing.plane != null
	if drawing.plane == null:
		return
	var plane: RefCounted = drawing.plane
	var side := Feel.SHEET / mm
	(_sheet.mesh as QuadMesh).size = Vector2(side, side)
	var across := G.vec(plane.across)
	var up := G.vec(plane.up)
	_sheet.transform = Transform3D(Basis(across, up, across.cross(up)), G.vec(drawing.plane_at()))
	var colour := INK if plane.axis < 0 else axis_colour(plane.axis)
	_sheet_material.set_shader_parameter("sheet_mm", Vector2(side, side))
	_sheet_material.set_shader_parameter("minor_mm", SketchMath.grid_step(Feel.SHEET_GRID / mm))
	_sheet_material.set_shader_parameter("fade_mm", 0.05 / mm)
	_sheet_material.set_shader_parameter("tint", Color(colour, 0.07))
	for one in [["u_axis_color", plane.across], ["v_axis_color", plane.up]]:
		var k := G.axis_of(one[1], 1e-6)
		_sheet_material.set_shader_parameter(one[0], INK if k < 0 else axis_colour(k, 0.9))


# Text.

func _put(l: Label3D, at: Vector3, text: String, above: float) -> void:
	l.position = at
	if l.text != text:
		l.text = text
	var off := Vector2(0.0, above / Feel.LABEL_PIXEL)
	if l.offset != off:
		l.offset = off
	l.visible = true


func show_says(world_at: Vector3, says: String, keeps: String, wrong: String) -> void:
	## The words at the hand: `wrong` in place of the others while there is one.
	var top := wrong if wrong != "" else says
	_says.visible = top != ""
	_keeps.visible = keeps != "" and wrong == ""
	if not _says.visible and not _keeps.visible:
		return
	var at := to_local(world_at)
	if _says.visible:
		_put(_says, at, _wrapped(top), Feel.SAYS_ABOVE)
		_says.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		_says.modulate = View2D.FAILED_COLOUR if wrong != "" else INK
	if _keeps.visible:
		_put(_keeps, at, _wrapped(keeps), Feel.SAYS_ABOVE - 0.004)
		_keeps.vertical_alignment = VERTICAL_ALIGNMENT_TOP


func hide_says() -> void:
	_says.visible = false
	_keeps.visible = false


func said() -> String:
	return _says.text if _says.visible else ""


static func _wrapped(text: String, most := 38) -> String:
	## A long sentence in lines, so that it is no wider than what the eye takes in at once.
	var out := PackedStringArray()
	var line := ""
	for word in text.split(" "):
		if line != "" and line.length() + word.length() >= most:
			out.append(line)
			line = word
		else:
			line = word if line == "" else line + " " + word
	out.append(line)
	return "\n".join(out)


func show_notes(notes: Array, selected: Array, pointed: String, blamed: Array) -> void:
	## The labels of the sizes and the marks of the relations (notes.gd), each on its own label out of a pool.
	_notes = notes
	while _pool.size() < notes.size():
		_pool.append(_label("Note", Feel.SIZE_FONT, View2D.DIM_COLOUR))
	for i in _pool.size():
		var l: Label3D = _pool[i]
		if i >= notes.size():
			l.visible = false
			continue
		var n: Notes.Note = notes[i]
		var font := Feel.SIZE_FONT if n.is_size else Feel.MARK_FONT
		if l.font_size != font:
			l.font_size = font
		_put(l, G.vec(n.at), n.text, _above(n))
	var s := Strokes.new()
	for n in notes:
		for g in n.guides:
			s.line(G.vec(g[0]), G.vec(g[1]), Color(View2D.DIM_COLOUR, 0.7), Feel.THIN_WIDTH)
	s.put_in(_guides)
	light_notes(selected, pointed, blamed)
	built["notes"] += 1


func light_notes(selected: Array, pointed: String, blamed: Array) -> void:
	for i in _notes.size():
		var n: Notes.Note = _notes[i]
		var colour: Color = View2D.DIM_COLOUR if n.is_size else View2D.CONSTRAINT_GLYPH_COLOUR
		if blamed.has(n.id):
			colour = View2D.FAILED_COLOUR
		elif selected.has(n.id):
			colour = tokens.warn
		elif n.id == pointed and n.id != "":
			colour = tokens.accent
		if _pool[i].modulate != colour:
			_pool[i].modulate = colour


static func _above(n: Notes.Note) -> float:
	return n.side * (Feel.LABEL_OFF + n.step * Feel.LABEL_PIXEL * Feel.MARK_FONT * 1.1)


func note_at(aim: Aim, slack: float) -> String:
	## The size or relation whose label the hand is on, or within `slack` metres of it, or "". The nearer middle wins.
	var best := ""
	var gap := INF
	for n in _notes:
		if n.id == "":
			continue
		var centre := G.along(n.at, aim.up, _above(n) / mm)
		var d := aim.from_point(centre)
		if not aim.sees(centre):
			continue
		if aim.is_tip and absf(G.dot(d, aim.direction)) > 2.0 * aim.at0:
			continue
		var x := absf(G.dot(d, aim.right)) * mm
		var y := absf(G.dot(d, aim.up)) * mm
		var font := Feel.SIZE_FONT if n.is_size else Feel.MARK_FONT
		if x <= half_width(n.text, font) + slack and y <= font * Feel.LABEL_PIXEL * 0.6 + slack and maxf(x, y) < gap:
			gap = maxf(x, y)
			best = n.id
	return best


static func half_width(text: String, font: int) -> float:
	return text.length() * font * Feel.LABEL_PIXEL * 0.29
