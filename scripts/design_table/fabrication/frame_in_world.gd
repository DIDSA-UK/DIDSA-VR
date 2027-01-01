extends Node3D
## The open frame at its own size, where the part on the table sits in the world (its place there is empty while it is on the table): the members, the rest of the part, and
## a dot at each joint. The meshes are the table's own (members_view.gd), so a change costs nothing more here. A joint or a member can be pulled on here as on the table;
## what that opens is the same (table_frame.gd). It is no part of the arena: nothing grabs, hides, saves or publishes it.
##
## It takes and casts no shadow. With 204 members, taking the sun's soft shadow was half of the time of a picture (docs/design-table.md, "Fabrication"), and the
## stripes that a rack throws on itself hide the joints. Cut by the section plane or a room, it wears the clip shader like any part.

const Look := preload("res://scripts/design_table/fabrication/look.gd")
const MembersView := preload("res://scripts/design_table/fabrication/members_view.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")
const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const Dots := preload("res://scripts/design_table/fabrication/dots.gd")
const Strokes := preload("res://scripts/design_table/sketch3d/strokes.gd")
const LaserPick := preload("res://scripts/laser_pick.gd")
const RoomClip := preload("res://scripts/room/room_clip.gd")
const RoomRegistry := preload("res://scripts/room/room_registry.gd")
const EDGE_SHADER := preload("res://shaders/edge_lines.gdshader")

var shown := false ## the user wants it
var dots: Dots

var _table
var _view: MembersView
var _rest: MeshInstance3D
var _all: MeshInstance3D
var _edges: MeshInstance3D
var _lit: MeshInstance3D
var _line: MeshInstance3D
var _dress_key := []
var _hovered := []
var _layout: FrameLayout = null
var _members: Array = [] ## [id, from, to, half its section, the id of the whole member] of each line of each member, in the part's mm


func _init() -> void:
	name = "FrameInWorld"
	top_level = true
	visible = false


func setup(table: Node3D, view: MembersView) -> void:
	_table = table
	_view = view
	_rest = _node("Rest", null)
	_all = _node("Members", _material(Look.MEMBER))
	var edge := ShaderMaterial.new()
	edge.shader = EDGE_SHADER
	edge.set_shader_parameter("line_color", Look.EDGE)
	_edges = _node("Edges", edge)
	var lit := _material(Look.CHOSEN)
	lit.grow = true
	lit.grow_amount = Look.WORLD_GROW_MM
	_lit = _node("Lit", lit)
	_line = Strokes.node("Hovered", Strokes.material(true, 4))
	add_child(_line)
	dots = Dots.new(Look.WORLD_NEAR)
	add_child(dots)


func _node(called: String, material: Material) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.name = called
	n.material_override = material
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(n)
	return n


static func _material(colour: Color) -> StandardMaterial3D:
	var m := MembersView.material(colour)
	m.disable_receive_shadows = true
	return m


func follow(faces: bool) -> void:
	## Each frame: where the part is, what the table shows of it, and cut as the parts round it are.
	visible = shown and is_instance_valid(_table.seated) and is_instance_valid(_table.table_copy)
	if not visible:
		return
	var seated: MeshInstance3D = _table.seated
	var copy: MeshInstance3D = _table.table_copy
	global_transform = seated.global_transform
	var cut: bool = _table._main.session_section_tool().active or not RoomRegistry.rooms.is_empty()
	var slot := RoomRegistry.slot_of(seated)
	var rest: Mesh = null if _table.is_blank() or _table._view_empty else copy.mesh
	var look: Material = seated.material_override if rest == seated.mesh else null # (the part without its frame is another mesh, with looks of its own)
	var key := [rest, look, cut, slot]
	if key != _dress_key:
		_dress_key = key
		for n in [_rest, _all, _lit]:
			RoomClip.release(n)
		_rest.mesh = rest
		_rest.material_override = look
		if cut:
			for n in [_rest, _all, _lit]:
				RoomClip.assign(n, slot)
			_lit.material_override.render_priority = 1 # (the clip shader does not grow it: drawn after the members, at the same places, it covers them)
		for n in [_edges, _line]:
			RoomClip.sync_node(_all, n)
	_all.mesh = _view.shape()
	_edges.mesh = _view.edges_shape()
	_lit.mesh = _view.lit_shape()
	_all.visible = faces
	_rest.visible = faces


func under(its: FrameLayout, origin: Vector3, dir: Vector3) -> Dictionary:
	## {joint} or {member} with its {distance}: what the laser is on here, or {}. Of the members the nearest; a joint goes before that one when it is its own, or
	## no further off. Nothing where a room cuts the frame away, or when a part of the arena stands before it.
	if not visible or its == null:
		return {}
	var found := _member_under(its, origin, dir)
	var within := INF
	if not found.is_empty():
		within = found["distance"] + maxf(found["half"] * 3.0, Look.DOT_REACH * maxf(found["distance"] / Look.WORLD_NEAR, 1.0))
	var joint := dots.under(self, origin, dir, func(j: Dictionary, at: Vector3, distance: float) -> bool:
		return _is_seen(at) and (distance < within or j["ends"].any(func(e: String) -> bool: return FrameState.member_of_end(e) == found["whole"])))
	if not joint.is_empty():
		found = joint
	if found.is_empty() or _hidden_behind_a_part(origin, dir, found["distance"] - Look.WORLD_NEAR * 0.1):
		return {}
	return found


func _member_under(its: FrameLayout, origin: Vector3, dir: Vector3) -> Dictionary:
	_read(its)
	var scale := maxf(global_basis.get_scale().x, 1e-9)
	var inside := global_transform.affine_inverse()
	var from := inside * origin
	var to := inside * (origin + dir * Look.WORLD_REACH)
	var best := {}
	for m in _members:
		var near := Geometry3D.get_closest_points_between_segments(from, to, m[1], m[2])
		var distance := from.distance_to(near[0]) * scale
		if near[0].distance_to(near[1]) <= maxf(m[3], Look.LINE_REACH / scale) and (best.is_empty() or distance < best["distance"]):
			if _is_seen(global_transform * near[1]):
				best = {"member": m[0], "distance": distance, "half": m[3] * scale, "whole": m[4]}
	return best


func _is_seen(at: Vector3) -> bool:
	## Whether a room leaves this place of the frame, as the shader has it (the section plane does not stop the laser, as with the parts).
	return RoomRegistry.part_visible_at(_table.seated, at)


func _read(its: FrameLayout) -> void:
	if its == _layout:
		return
	_layout = its
	_members = []
	for m in its.answer["members"]:
		var half := FrameState.half_size(its.state.section_by_key(m["section"]).get("section", {}))
		for id in m["line_ids"]:
			var ends := its.segment_of(id)
			if not ends.is_empty():
				_members.append([id, ends[0], ends[1], half, m["id"]])


func _hidden_behind_a_part(origin: Vector3, dir: Vector3, distance: float) -> bool:
	if distance <= 0.0:
		return false
	return not LaserPick.ray(get_world_3d(), origin, dir, distance, func(part: Node3D) -> int:
		return LaserPick.HIT if part.is_in_group("grabbable_parts") and part.is_visible_in_tree() else LaserPick.SKIP, 0xFFFFFFFF, RoomRegistry.part_visible_at).is_empty()


func hover(its: FrameLayout, member: String) -> void:
	## A line through the member the laser is on; "" for none.
	var key := [member, its if member != "" else null]
	if key == _hovered:
		return
	_hovered = key
	var s := Strokes.new()
	var ends: Array = its.segment_of(member) if its != null and member != "" else []
	if not ends.is_empty():
		s.line(ends[0], ends[1], Look.CHOSEN, Look.WORLD_LINE)
	s.put_in(_line)


static func row_before(eye: Vector3, joint: Vector3, looking: Vector3) -> Transform3D:
	## Where the small models of a joint that was opened here stand: before whoever opened it, towards the joint and under the line on which it is seen.
	var to := joint - eye
	var way := to * Vector3(1, 0, 1)
	var away := way.length()
	way = way / away if away > 0.05 else (looking * Vector3(1, 0, 1)).normalized()
	if way.length_squared() < 0.5:
		way = Vector3.FORWARD
	var out := clampf(away * 0.8, Look.ROW_NEAREST, Look.ROW_AWAY)
	var sight := clampf(to.y * out / maxf(away, out), -Look.ROW_LOWEST, 0.0) # (never over the eyes, nor at the feet)
	return Transform3D(Basis.looking_at(way, Vector3.UP), eye + way * out + Vector3.UP * (sight - Look.ROW_UNDER_SIGHT))
