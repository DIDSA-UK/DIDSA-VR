extends Node3D
## The part's ORIGIN AND AXES, drawn on the table's copy when the Visibility drawer's "Origin, axes" tile is on: a small ball at the origin and the X, Y and Z
## axes as thin lines (X red, Y green, Z blue, the colours of the flat app). A child of the copy, so its frame is the part's own, in millimetres.
##
## O5b (docs/origin-scope.md section 10): the point and the axes can be PICKED. They have no collider, so `pick()` tests a ray against them by hand (origin_pick.gd),
## the way plane_markers.gd tests its squares; `set_hover` / `set_chosen` light what the laser is on / what a feature has taken. The same node is drawn on a placed
## component in the world while the Mates tool or Measure is picking (world_origin.gd), where its frame is the occurrence's.

const OriginPick := preload("res://scripts/origin_pick.gd")
const CutBox := preload("res://scripts/design_table/cut_box.gd")
const SHORTEST := 0.12 ## world metres an axis is at least
const NAME_AT := 0.50 ## world metres along an axis that its name is at most
const COLOURS := {"X": Color(1.0, 0.35, 0.35), "Y": Color(0.40, 0.90, 0.50), "Z": Color(0.35, 0.55, 1.0)}
const BALL_COLOUR := Color(0.92, 0.92, 0.95)
const DIRECTIONS := {"X": Vector3(1, 0, 0), "Y": Vector3(0, 1, 0), "Z": Vector3(0, 0, 1)}
const FaceHighlight := preload("res://scripts/face_highlight.gd")
const HOT := Color(1.0, 0.95, 0.35) ## what the laser is on
const GHOST := Color(1.0, 0.62, 0.22, 0.6) ## a switched-off item whose row is selected: the selection's orange (face_highlight.gd), see-through (a thin line needs more than a face)
const CHOSEN := Color(1.0, 0.82, 0.30) ## what a feature or a mate has taken

var length := 100.0 ## mm each axis reaches from the origin
var cut: CutBox = null ## what the part is cut off at (in its mm), or null: nothing beyond it can be pointed at
var hovered := "" ## "origin" | "x" | "y" | "z" | ""
var chosen: Array = [] ## items a feature or mate has taken (a few can be: a mate's two sides, a pattern's two directions)

var _scale_m_per_mm := 0.003
var _made_length := 100.0 ## the length and the scale it was made for
var _made_scale := 0.003
var _thick := 1.0 ## how many times thicker (in mm) than it was made
var _rest := true ## the Visibility drawer's "Origin, axes" tile (the part's origin and axes shown at rest)
var ghost := "" ## see set_ghost
var _picking := false ## a feature is PICKING an origin axis (Revolve's axis, a Pattern's direction or axis, Move Face / Move Body): the axes show whatever the tile says...
var _user_hidden := false ## ...unless the user switched them off on purpose (the tile / the Origin rows' eyes), as for the reference planes
var _materials := {} ## item -> StandardMaterial3D
var _base := {} ## item -> Color
var _labels := {} ## item -> Label3D
var _meshes := {} ## item -> MeshInstance3D


func setup(p_length: float, scale_m_per_mm: float) -> void:
	length = p_length
	_scale_m_per_mm = maxf(scale_m_per_mm, 0.000001)
	_made_length = length
	_made_scale = _scale_m_per_mm
	_thick = 1.0
	var radius := 0.0009 / _scale_m_per_mm # world metres turned into the part's millimetres
	for axis in DIRECTIONS:
		var mesh := FaceHighlight.tube_mesh(PackedVector3Array([Vector3.ZERO, (DIRECTIONS[axis] as Vector3) * length]), radius)
		if mesh == null:
			continue
		var line := MeshInstance3D.new()
		line.name = "Axis" + axis
		line.mesh = mesh
		var item := String(axis).to_lower()
		line.material_override = _material(item, COLOURS[axis])
		line.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(line)
		_meshes[item] = line
		var label := Label3D.new()
		label.text = axis
		label.font_size = 40
		label.pixel_size = 0.0004 / _scale_m_per_mm
		label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
		label.no_depth_test = true
		label.outline_size = 8
		label.modulate = COLOURS[axis]
		label.position = (DIRECTIONS[axis] as Vector3) * length * 1.04
		add_child(label)
		_labels[item] = label
	var ball := MeshInstance3D.new()
	ball.name = "Origin"
	var sphere := SphereMesh.new()
	sphere.radius = radius * 2.4
	sphere.height = radius * 4.8
	ball.mesh = sphere
	ball.material_override = _material("origin", BALL_COLOUR)
	ball.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ball)
	_meshes["origin"] = ball


func fit(scale_m_per_mm: float) -> void:
	## The part is this large now: the axes keep their thickness, the ball and the names their size, and an axis does not get too short to point at.
	if is_equal_approx(scale_m_per_mm, _scale_m_per_mm):
		return
	_scale_m_per_mm = scale_m_per_mm
	_thick = _made_scale / scale_m_per_mm
	length = maxf(_made_length, SHORTEST / scale_m_per_mm)
	for axis in DIRECTIONS:
		var item := String(axis).to_lower()
		var along: Vector3 = DIRECTIONS[axis]
		if _meshes.has(item):
			(_meshes[item] as Node3D).scale = (Vector3.ONE - along) * _thick + along * (length / _made_length)
			(_labels[item] as Label3D).pixel_size = 0.0004 / scale_m_per_mm
			(_labels[item] as Label3D).position = along * minf(length, NAME_AT / scale_m_per_mm) * 1.04
	_restyle()


func set_rest(on: bool) -> void:
	_rest = on
	_apply_visibility()


func set_picking(on: bool) -> void:
	_picking = on
	_apply_visibility()


func set_user_hidden(on: bool) -> void:
	_user_hidden = on
	_apply_visibility()


func set_ghost(item: String) -> void:
	## The point or axis of a switched-off origin whose Build row is selected, alone and see-through in the selection's colour; it cannot be pointed at. "" = none.
	if ghost != item:
		ghost = item
		_apply_visibility()


func _shows() -> bool:
	return _rest or (_picking and not _user_hidden)


func _apply_visibility() -> void:
	visible = _shows() or ghost != ""
	for item in _meshes:
		(_meshes[item] as Node3D).visible = _shows() or item == ghost
	for item in _labels:
		(_labels[item] as Node3D).visible = _shows() or item == ghost
	_restyle()


func pick(origin_local: Vector3, dir_local: Vector3, reach_m := 0.02) -> Dictionary:
	## The item a ray (in the part's frame) meets: {item, miss, along, point} or {} (origin_pick.gd). `reach_m` is how far from a drawn line the ray may pass, in world metres
	## (the point gets twice that: it is a ball, and the three axes meet in it); nothing is hit while the node is hidden.
	if not _shows() or not visible or length <= 0.0:
		return {}
	var reach := reach_m / _scale_m_per_mm
	var found := OriginPick.hit(origin_local, dir_local, length, reach * 2.0, reach)
	return {} if not found.is_empty() and cut != null and not cut.contains(found["point"]) else found


func set_hover(item: String) -> void:
	if hovered != item:
		hovered = item
		_restyle()


func set_chosen(items: Array) -> void:
	chosen = items.duplicate()
	_restyle()


func _material(item: String, colour: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	m.albedo_color = colour
	_materials[item] = m
	_base[item] = colour
	return m


func _restyle() -> void:
	for item in _materials:
		var colour: Color = _base[item]
		if chosen.has(item):
			colour = CHOSEN
		if item == hovered:
			colour = HOT
		var see_through: bool = item == ghost and not _shows()
		if see_through:
			colour = GHOST
		(_materials[item] as StandardMaterial3D).transparency = BaseMaterial3D.TRANSPARENCY_ALPHA if see_through else BaseMaterial3D.TRANSPARENCY_DISABLED
		(_materials[item] as StandardMaterial3D).albedo_color = colour
		if item == "origin" and _meshes.has(item):
			(_meshes[item] as MeshInstance3D).scale = Vector3.ONE * _thick * (1.5 if item == hovered or chosen.has(item) else 1.0) # (the ball swells; a line only changes colour: a tube's thickness runs across its own axis)
