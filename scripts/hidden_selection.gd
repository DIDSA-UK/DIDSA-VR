extends Node3D
## What is SELECTED and HIDDEN, drawn see-through: a hidden part keeps its place in the world while it is selected, so a part picked on its tree row can be found, and a
## part that stays selected after Hide reads as hidden instead of vanishing. The look is the selection's own (controller.gd's yellow overlay), fainter, with the part's CAD
## edges in the same yellow. The flat app does the same (hidden_selection.dart); the design table's BUILD rows have their own (design_table/table_ghost.gd).
##
## A part's children are hidden with it, so the picture is a stand-in here, one per part, following the part's pose every frame. Drawn only: no collider, so the laser and
## the grips never meet it, and the part itself stays `visible = false` for everything that asks (the trees, Isolate, the live session).
## NOT drawn for a part that is hidden because it is shown somewhere else: the one on the design table, and a seed whose copy an Assembly Room holds.

const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const LightShader := preload("res://shaders/tree_light_clip.gdshader") ## (one-sided, no depth, clipped like the part)
const EdgeShader := preload("res://shaders/edge_lines.gdshader")
const EdgeOverlay := preload("res://scripts/edge_overlay.gd")
const RoomClip := preload("res://scripts/room/room_clip.gd")
const ClipGlobals := preload("res://scripts/clip_globals.gd")

const FACE_SHARE := 0.6 ## of the selection overlay's own alpha (0.35), so a flash of the selection (pulse_selection) flashes the stand-in too
const MAX_MESH_EDGES := 32 ## a part with no CAD edges has them worked out from its mesh, which is slow: at most this many at a time, the rest are faces only

var hands: Array = [] ## the controllers whose selection is drawn (controller.gd: selected_parts, selection_colour)
var shown_elsewhere := Callable() ## () -> Array: the parts hidden because they are drawn somewhere else
var _ghosts := {} ## part -> {node: MeshInstance3D, mesh: Mesh, hand}
var _faces := {} ## hand -> ShaderMaterial
var _lines: ShaderMaterial
var _strokes: ShaderMaterial ## the same colour for a part that has only sketches


func _init() -> void:
	name = "HiddenSelection"
	ClipGlobals.ensure()
	_lines = ShaderMaterial.new()
	_lines.shader = EdgeShader
	_strokes = HiddenBodies.WorldSketches.material_in(Color.WHITE)


func _process(_delta: float) -> void:
	sync()


func sync() -> void:
	var wanted := {}
	for hand in hands:
		if not is_instance_valid(hand):
			continue
		for part in hand.selected_parts():
			if _is_hidden(part):
				wanted[part] = hand
	if not wanted.is_empty() and shown_elsewhere.is_valid():
		for part in shown_elsewhere.call():
			wanted.erase(part)
	for part in _ghosts.keys():
		if not is_instance_valid(part) or not wanted.has(part) or _ghosts[part]["mesh"] != _picture(part)["mesh"] or _ghosts[part]["hand"] != wanted[part]:
			_drop(part)
	for part in wanted:
		if not _ghosts.has(part):
			_ghosts[part] = {"node": _build(part, wanted[part]), "mesh": _picture(part)["mesh"], "hand": wanted[part]}
		var node: MeshInstance3D = _ghosts[part]["node"]
		node.global_transform = (part as Node3D).global_transform
		RoomClip.sync_node(part, node)
		for child in node.get_children():
			RoomClip.sync_node(part, child)
	for hand in _faces:
		if is_instance_valid(hand):
			_paint(hand)


func ghost_of(part: Node) -> MeshInstance3D:
	return _ghosts[part]["node"] if _ghosts.has(part) else null


func count() -> int:
	return _ghosts.size()


func _is_hidden(part) -> bool:
	## Hidden itself, or every body of it, in a place that is shown (a part of a closed room is not drawn at all).
	if not is_instance_valid(part) or not (part is MeshInstance3D) or (part as MeshInstance3D).mesh == null or not (part as Node).is_inside_tree() or ((part as MeshInstance3D).visible and not HiddenBodies.shows_nothing(part)):
		return false
	var parent := (part as Node).get_parent() as Node3D
	return parent == null or parent.is_visible_in_tree()


func _picture(part: MeshInstance3D) -> Dictionary:
	## What a selected part is drawn from: what it shows, or all of it when it shows nothing.
	if not HiddenBodies.WorldSketches.has_faces(part) and bool(part.get_meta("blank", false)):
		var drawn := HiddenBodies.WorldSketches.of_part(part)
		return {"mesh": drawn.mesh(not HiddenBodies.WorldSketches.shown(part)) if drawn != null else null, "lines": true} # (only sketches: its lines)
	if HiddenBodies.shows_nothing(part):
		return HiddenBodies.whole_of(part)
	return {"mesh": part.mesh, "topology": part.get_meta("topology", {})}


func _build(part: MeshInstance3D, hand: Object) -> MeshInstance3D:
	var from := _picture(part)
	var node := MeshInstance3D.new()
	node.name = "HiddenSelected"
	node.mesh = from["mesh"]
	node.material_override = _face_material(hand)
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	if from.has("lines"):
		node.mesh = null
		if from["mesh"] != null:
			node.add_child(HiddenBodies.WorldSketches.picture(part, _strokes))
		return node
	var segments := PackedVector3Array()
	if part.has_meta("topology"):
		segments = EdgeOverlay.lines_from_topology(from["topology"])
	elif _ghosts.size() < MAX_MESH_EDGES:
		segments = EdgeOverlay.lines_from_mesh(from["mesh"])
	var line_mesh := EdgeOverlay.build_mesh(segments)
	if line_mesh != null:
		var lines := MeshInstance3D.new()
		lines.name = "Edges"
		lines.mesh = line_mesh
		lines.material_override = _lines
		lines.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		node.add_child(lines)
	return node


func _face_material(hand: Object) -> ShaderMaterial:
	if not _faces.has(hand):
		var m := ShaderMaterial.new()
		m.shader = LightShader
		m.set_shader_parameter("grow_m", 0.0)
		m.render_priority = 2
		_faces[hand] = m
		_paint(hand)
	return _faces[hand]


func _paint(hand: Object) -> void:
	var c: Color = hand.selection_colour()
	(_faces[hand] as ShaderMaterial).set_shader_parameter("colour", Color(c.r, c.g, c.b, c.a * FACE_SHARE))
	_lines.set_shader_parameter("line_color", Color(c.r, c.g, c.b))
	_strokes.set_shader_parameter("line_colour", Color(c.r, c.g, c.b))


func _drop(part) -> void:
	var node = _ghosts[part]["node"]
	_ghosts.erase(part)
	if is_instance_valid(node):
		(node as Node).queue_free()
