extends Node3D
## The part's ORIGIN AND AXES, drawn on the table's copy when the Visibility drawer's "Origin, axes" tile is on: a small ball at the origin and the X, Y and Z
## axes as thin lines (X red, Y green, Z blue, the colours of the flat app). A child of the copy, so its frame is the part's own, in millimetres.
##
## O5b (docs/origin-scope.md section 10): the point and the axes can be PICKED. They have no collider, so `pick()` tests a ray against them by hand (origin_pick.gd),
## the way plane_markers.gd tests its squares; `set_hover` / `set_chosen` light what the laser is on / what a feature has taken. The same node is drawn on a placed
## component in the world while the Mates tool or Measure is picking (world_origin.gd), where its frame is the occurrence's.

const OriginPick := preload("res://scripts/origin_pick.gd")
const COLOURS := {"X": Color(1.0, 0.35, 0.35), "Y": Color(0.40, 0.90, 0.50), "Z": Color(0.35, 0.55, 1.0)}
const BALL_COLOUR := Color(0.92, 0.92, 0.95)
const DIRECTIONS := {"X": Vector3(1, 0, 0), "Y": Vector3(0, 1, 0), "Z": Vector3(0, 0, 1)}
const FaceHighlight := preload("res://scripts/face_highlight.gd")
const HOT := Color(1.0, 0.95, 0.35) ## what the laser is on
const CHOSEN := Color(1.0, 0.82, 0.30) ## what a feature or a mate has taken

var length := 100.0 ## mm each axis reaches from the origin
var hovered := "" ## "origin" | "x" | "y" | "z" | ""
var chosen: Array = [] ## items a feature or mate has taken (a few can be: a mate's two sides, a pattern's two directions)

var _scale_m_per_mm := 0.003
var _rest := true ## the Visibility drawer's "Origin, axes" tile (the part's origin and axes shown at rest)
var _picking := false ## a feature is PICKING an origin axis (Revolve's axis, a Pattern's direction or axis, Move Face / Move Body): the axes show whatever the tile says...
var _user_hidden := false ## ...unless the user switched them off on purpose (the tile / the Origin rows' eyes), as for the reference planes
var _materials := {} ## item -> StandardMaterial3D
var _base := {} ## item -> Color
var _meshes := {} ## item -> MeshInstance3D


func setup(p_length: float, scale_m_per_mm: float) -> void:
	length = p_length
	_scale_m_per_mm = maxf(scale_m_per_mm, 0.000001)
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


func set_rest(on: bool) -> void:
	_rest = on
	_apply_visibility()


func set_picking(on: bool) -> void:
	_picking = on
	_apply_visibility()


func set_user_hidden(on: bool) -> void:
	_user_hidden = on
	_apply_visibility()


func _apply_visibility() -> void:
	visible = _rest or (_picking and not _user_hidden)


func pick(origin_local: Vector3, dir_local: Vector3, reach_m := 0.02) -> Dictionary:
	## The item a ray (in the part's frame) meets: {item, miss, along, point} or {} (origin_pick.gd). `reach_m` is how far from a drawn line the ray may pass, in world metres
	## (the point gets twice that: it is a ball, and the three axes meet in it); nothing is hit while the node is hidden.
	if not visible or length <= 0.0:
		return {}
	var reach := reach_m / _scale_m_per_mm
	return OriginPick.hit(origin_local, dir_local, length, reach * 2.0, reach)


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
		(_materials[item] as StandardMaterial3D).albedo_color = colour
		if item == "origin" and _meshes.has(item):
			(_meshes[item] as MeshInstance3D).scale = Vector3.ONE * (1.5 if item == hovered or chosen.has(item) else 1.0) # (the ball swells; a line only changes colour: a tube's thickness runs across its own axis)
