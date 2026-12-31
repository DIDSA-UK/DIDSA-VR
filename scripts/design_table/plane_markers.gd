extends Node3D
## The three fixed reference planes (XY, XZ, YZ) drawn as faint squares through the part's origin, so a sketch can be started
## on one by pointing the laser at it — "pick a sketch plane by lasering a face or plane in the table space". Faces of the part
## are picked by the ordinary ray test; these planes have no collider (they'd shield the part), so they're hit-tested by hand
## here with the same ray-plane maths the sketch sheet uses. A child of the table's copy of the part: its frame is the part's
## own, in millimetres, and the colours match DIDSA-CAD's (XY blue, XZ green, YZ red).

const SketchMath := preload("res://scripts/design_table/sketch_math.gd")

const CutBox := preload("res://scripts/design_table/cut_box.gd")

const SIDE := Vector2(0.20, 0.60) ## world metres a square is at least and at most (at the fitted size it is about 0.4)
const COLOURS := {"XY": Color(0.35, 0.55, 1.0), "XZ": Color(0.40, 0.90, 0.50), "YZ": Color(1.0, 0.45, 0.45)}
const IDLE_ALPHA := 0.13
const HOT_ALPHA := 0.42

var extent := 100.0 ## mm, each square's side: when the part has its fitted size, and as long as that is within SIDE
var side := 100.0 ## mm, as it is now
var cut: CutBox = null ## what the part is cut off at (in its mm), or null: a square can not be pointed at beyond it
var _new: MeshInstance3D = null
var _new_at := {}
var hovered := ""
var chosen := ""
var ghost := "" ## see set_ghost

var _quads := {}
var _materials := {}
var _homes := {} ## plane name -> the square's middle in the part's frame, for the whole part
var _centres := {} ## the same as it is now: a square that is smaller than its `extent` goes along to where the part is looked at
var _scale_m_per_mm := 0.003
var _part_centre := Vector3.ZERO
var _looked_at := Vector3.INF
const LABEL_PIXEL := 0.0004 ## metres
var _custom := {} ## key ("plane:<feature id>") -> basis: the planes the user made with Create Plane, offered like the three fixed ones
const GHOST_COLOUR := Color(1.0, 0.62, 0.22, 0.2) ## face_highlight.gd's second pick colour, as see-through as table_ghost.gd's faces
const CUSTOM_COLOUR := Color(1.0, 0.82, 0.30)
## Two reasons for a square to be drawn: the editor is PICKING a plane (every square shows), or the Visibility drawer has it on AT REST (the three
## reference planes with one switch, each made plane with its own). Picking is set_markers_visible(); rest is set_rest_fixed / set_rest_custom.
var picking := true
var _rest_fixed := false
var _rest_custom := {} ## key -> bool
var _not_offered: Array = [] ## keys of made planes left out of the running pick
var _fixed_hidden := false ## the user switched the reference planes off: not even plane picking draws them (until they are switched on again)


func setup(p_extent: float, part_centre: Vector3, scale_m_per_mm: float) -> void:
	extent = p_extent
	side = p_extent
	_part_centre = part_centre
	_scale_m_per_mm = maxf(scale_m_per_mm, 0.000001)
	for name in SketchMath.FIXED:
		var b := SketchMath.fixed_basis(name)
		# Centre each square on the part: its middle projected onto the plane.
		var centre: Vector3 = part_centre - (b["n"] as Vector3) * (part_centre - (b["origin"] as Vector3)).dot(b["n"])
		_centres[name] = centre
		_homes[name] = centre
		var node := MeshInstance3D.new()
		node.name = "Plane" + name
		var quad := QuadMesh.new()
		quad.size = Vector2(extent, extent)
		var mat := StandardMaterial3D.new()
		mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
		mat.render_priority = 0
		quad.material = mat
		node.mesh = quad
		node.transform = Transform3D(Basis(b["x"], b["y"], b["n"]), centre)
		add_child(node)
		var label := Label3D.new()
		label.text = name
		label.font_size = 40
		label.pixel_size = LABEL_PIXEL / _scale_m_per_mm
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.outline_size = 8
		label.modulate = COLOURS[name]
		label.position = Vector3(extent * 0.42, extent * 0.42, 0.0)
		node.add_child(label)
		_quads[name] = node
		_materials[name] = mat
	_restyle()


func fit(scale_m_per_mm: float, looked_at: Vector3) -> void:
	## The part is this large now, and `looked_at` (in its frame) is the middle of what is seen of it. The squares and their names keep to a size one can use.
	var now := clampf(extent, SIDE.x / scale_m_per_mm, SIDE.y / scale_m_per_mm)
	if is_equal_approx(now, side) and is_equal_approx(scale_m_per_mm, _scale_m_per_mm) and (now >= extent or looked_at.distance_to(_looked_at) < 0.01 * now):
		return
	_scale_m_per_mm = scale_m_per_mm
	_looked_at = looked_at
	side = now
	if _new != null and _new.visible:
		_place_new()
	for name in _quads:
		var b := _basis_of(name)
		var home: Vector3 = _homes[name]
		var room := maxf(extent - side, 0.0) * 0.5 # it stays on the square it was
		var off: Vector3 = looked_at - home
		_centres[name] = home + (b["x"] as Vector3) * clampf(off.dot(b["x"]), -room, room) + (b["y"] as Vector3) * clampf(off.dot(b["y"]), -room, room)
		var node: MeshInstance3D = _quads[name]
		(node.mesh as QuadMesh).size = Vector2(side, side)
		node.position = _centres[name]
		var label: Label3D = node.get_child(0)
		label.pixel_size = LABEL_PIXEL / scale_m_per_mm
		label.position = Vector3(side * 0.42, side * 0.42, 0.0)


func intersect(origin_local: Vector3, dir_local: Vector3) -> Dictionary:
	## The nearest plane square the ray meets, in the part's frame: {plane, t, point} or {} (t in part-mm along dir_local,
	## so only comparable between planes of this ray).
	var best := {}
	var best_t := INF
	var half := side * 0.5
	for name in _plane_names():
		if not shows(name):
			continue # a square the user hid cannot be pointed at either
		var b: Dictionary = _basis_of(name)
		var denom: float = dir_local.dot(b["n"])
		if absf(denom) < 0.000001:
			continue
		var t: float = ((b["origin"] as Vector3) - origin_local).dot(b["n"]) / denom
		if t < 0.0 or t >= best_t:
			continue
		var point: Vector3 = origin_local + dir_local * t
		var rel: Vector3 = point - (_centres[name] as Vector3)
		if absf(rel.dot(b["x"])) <= half and absf(rel.dot(b["y"])) <= half and (cut == null or cut.contains(point)):
			best_t = t
			best = {"plane": name, "t": t, "point": point}
	return best


func nearest(point_local: Vector3, within: float) -> Dictionary:
	## The nearest plane square within `within` mm of a place in the part's frame, as `intersect` gives it: for the tip of the controller.
	var best := {}
	var half := side * 0.5
	for name in _plane_names():
		if not shows(name):
			continue
		var b: Dictionary = _basis_of(name)
		var off: float = (point_local - (b["origin"] as Vector3)).dot(b["n"])
		var rel: Vector3 = point_local - (_centres[name] as Vector3)
		if absf(off) < within and absf(rel.dot(b["x"])) <= half and absf(rel.dot(b["y"])) <= half and (cut == null or cut.contains(point_local - (b["n"] as Vector3) * off)):
			within = absf(off)
			best = {"plane": name, "t": within, "point": point_local - (b["n"] as Vector3) * off}
	return best


func shown_boxes() -> Array:
	## An AABB, in the part's frame, around each square that can be pointed at.
	var half := side * 0.5
	return _plane_names().filter(shows).map(func(name: String) -> AABB:
		var b: Dictionary = _basis_of(name)
		var across: Vector3 = (b["x"] as Vector3).abs() * half + (b["y"] as Vector3).abs() * half
		return AABB((_centres[name] as Vector3) - across, across * 2.0))


func _plane_names() -> Array:
	var names: Array = SketchMath.FIXED.keys()
	names.append_array(_custom.keys())
	return names


func _basis_of(name: String) -> Dictionary:
	return _custom[name] if _custom.has(name) else SketchMath.fixed_basis(name)


func _colour_of(name: String) -> Color:
	return CUSTOM_COLOUR if _custom.has(name) else COLOURS[name]


func show_new(at: Dictionary) -> void:
	## Where a plane is going to be ({at, way}, in the part's mm), as a square with a dot in its middle, or {}: it can not be pointed at. Its look is guessed: not tried on a headset.
	if _new != null:
		_new.visible = not at.is_empty()
	if at.is_empty():
		return
	if _new == null:
		_new = MeshInstance3D.new()
		_new.name = "NewPlane"
		var look := StandardMaterial3D.new()
		look.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		look.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		look.cull_mode = BaseMaterial3D.CULL_DISABLED
		look.albedo_color = Color(CUSTOM_COLOUR, 0.45)
		_new.material_override = look
		_new.mesh = QuadMesh.new()
		add_child(_new)
	_new_at = at
	_place_new()


func _place_new() -> void:
	(_new.mesh as QuadMesh).size = Vector2.ONE * side * 0.6
	var way: Vector3 = _new_at["way"]
	_new.transform = Transform3D(Basis.looking_at(way, Vector3.UP if absf(way.y) < 0.99 else Vector3.RIGHT), _new_at["at"])


func clear_custom() -> void:
	for key in _custom.keys():
		if _quads.has(key):
			(_quads[key] as Node).queue_free()
			_quads.erase(key)
			_materials.erase(key)
			_centres.erase(key)
			_homes.erase(key)
	_custom.clear()
	_rest_custom.clear()
	if hovered.begins_with("plane:"):
		hovered = ""
	if chosen.begins_with("plane:"):
		chosen = ""


func add_plane(key: String, basis: Dictionary, label_text: String) -> void:
	## A made plane (origin / x / y / n in the part's frame), a square as big as the fixed ones, centred where the plane is nearest the part's middle.
	if _custom.has(key) or basis.is_empty():
		return
	_custom[key] = basis
	var centre: Vector3 = _part_centre - (basis["n"] as Vector3) * (_part_centre - (basis["origin"] as Vector3)).dot(basis["n"])
	_centres[key] = centre
	_homes[key] = centre
	var node := MeshInstance3D.new()
	node.name = "Plane_" + key.replace(":", "_")
	var quad := QuadMesh.new()
	quad.size = Vector2(extent, extent)
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	node.mesh = quad
	node.transform = Transform3D(Basis(basis["x"], basis["y"], basis["n"]), centre)
	add_child(node)
	var label := Label3D.new()
	label.text = label_text
	label.font_size = 40
	label.pixel_size = LABEL_PIXEL / _scale_m_per_mm
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.outline_size = 8
	label.modulate = CUSTOM_COLOUR
	label.position = Vector3(extent * 0.42, extent * 0.42, 0.0)
	node.add_child(label)
	_quads[key] = node
	_materials[key] = mat
	_looked_at = Vector3.INF # (the next `fit` gives it its size)
	side = 0.0 if side != extent else side
	_restyle()
	_apply_visibility()


func has_plane(key: String) -> bool:
	return _custom.has(key)


func set_hover(plane_name: String) -> void:
	if hovered != plane_name:
		hovered = plane_name
		_restyle()


func set_chosen(plane_name: String) -> void:
	chosen = plane_name
	_restyle()


func set_markers_visible(on: bool) -> void:
	## Plane picking is on (or off): while it is on every square shows.
	picking = on
	_apply_visibility()


func set_rest_fixed(on: bool) -> void:
	_rest_fixed = on
	_apply_visibility()


func set_fixed_hidden(hidden: bool) -> void:
	_fixed_hidden = hidden
	_apply_visibility()


func set_rest_custom(key: String, on: bool) -> void:
	_rest_custom[key] = on
	_apply_visibility()


func set_ghost(plane_name: String) -> void:
	## The square of a HIDDEN plane whose Build row is selected, drawn in the selection's colour; `shows` stays false for it, so it cannot be pointed at. "" = none.
	if ghost != plane_name:
		ghost = plane_name
		_restyle()
		_apply_visibility()


func set_not_offered(keys: Array) -> void:
	## Made planes a pick must not offer (they come after the feature being edited): neither drawn nor pointed at until this is called with [].
	_not_offered = keys
	_apply_visibility()


func shows(plane_name: String) -> bool:
	if _not_offered.has(plane_name):
		return false
	if picking:
		# Picking shows every square, unless the user hid it on purpose (the reference planes' switch, a made plane's eye).
		return bool(_rest_custom.get(plane_name, true)) if _custom.has(plane_name) else not _fixed_hidden
	return bool(_rest_custom.get(plane_name, false)) if _custom.has(plane_name) else _rest_fixed


func _apply_visibility() -> void:
	var any := false
	for name in _quads:
		var shown: bool = shows(name) or name == ghost
		(_quads[name] as Node3D).visible = shown
		any = any or shown
	visible = any
	if ghost != "":
		_restyle() # (the ghost's colour goes when its plane is shown again)


func _restyle() -> void:
	for name in _materials:
		var c: Color = _colour_of(name)
		var alpha := IDLE_ALPHA
		if name == hovered or name == chosen:
			alpha = HOT_ALPHA
		if name == ghost and not shows(name):
			c = GHOST_COLOUR
			alpha = GHOST_COLOUR.a
		(_materials[name] as StandardMaterial3D).albedo_color = Color(c.r, c.g, c.b, alpha)
