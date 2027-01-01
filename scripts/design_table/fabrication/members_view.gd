extends Node3D
## The members of the open frame, drawn on the part's copy on the table (a child of it, in its mm). They come body by body from `POST .../mesh`, and only the ones that
## changed since come with a mesh: for a frame of 200 members that is a tenth of a second where the part's whole glb takes four. The frame itself is left out of the
## copy for as long (table_editor.gd left_out).

signal drawn
signal failed(words: String)

const Look := preload("res://scripts/design_table/fabrication/look.gd")
const Cutlist := preload("res://scripts/design_table/fabrication/cut_list.gd")

var built := 0 ## how often it was drawn (the tests read it)
var bodies := {} ## the id of a body of the frame -> its mesh, as body_mesh.gd reads one
var box := AABB() ## round all of them; no size while there are none
var lit: Array = [] ## the ids of the bodies that are lit

var _api: RefCounted
var _held := {} ## mesh key -> mesh; null for a body that is not of this frame
var _wanted := {} ## what was asked for last
var _asking := false
var _again := false
var _pairs := PackedVector3Array()
var _all: MeshInstance3D
var _edges: MeshInstance3D
var _lit: MeshInstance3D


func _init() -> void:
	name = "FrameMembers"
	_all = _node("Members", material(Look.MEMBER))
	_edges = _node("Edges", material(Look.EDGE, true))
	_lit = _node("Lit", material(Look.CHOSEN))
	(_lit.material_override as StandardMaterial3D).grow = true
	(_lit.material_override as StandardMaterial3D).grow_amount = Look.GROW_MM


static func material(colour: Color, unshaded := false) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = colour
	m.roughness = 0.6
	m.metallic_specular = 0.3
	if unshaded:
		m.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	return m


func _node(named: String, material: Material) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.name = named
	n.material_override = material
	add_child(n)
	return n


func ask(api: RefCounted, part_id: String, frame_id: String, rolled_back: Array, quality: float) -> void:
	## Draws the frame as the server has it now. One request is on its way at a time; what is asked for meanwhile is asked once more when that is answered.
	_api = api
	_wanted = {"part": part_id, "frame": frame_id, "back": rolled_back, "quality": quality}
	if _asking:
		_again = true
		return
	_asking = true
	while true:
		_again = false
		var of := _wanted
		var r: Dictionary = await api.meshes(of["part"], _held.keys(), of["back"], of["quality"])
		if not is_inside_tree():
			return
		if r["ok"] and _take(r["value"], of["frame"]):
			_draw()
		elif not r["ok"] and not _again:
			failed.emit(r["words"])
		if not _again:
			break
	_asking = false


func _take(got: Array, frame_id: String) -> bool:
	## False when a body of the frame came without a mesh that is not held either: it is asked for once more.
	var held := {}
	var its := {}
	for b in got:
		var mine: bool = b["body_id"].begins_with(frame_id + "#")
		var mesh: Variant = b["mesh"] if b["mesh"] != null else _held.get(b["key"])
		if mine and mesh == null:
			_held.erase(b["key"])
			_again = true
			return false
		held[b["key"]] = mesh if mine else held.get(b["key"])
		if mine:
			its[b["body_id"]] = mesh
	_held = held
	bodies = its
	return true


func clear() -> void:
	bodies = {}
	_held = {}
	_draw()


func _draw() -> void:
	built += 1
	var places := PackedVector3Array()
	var normals := PackedVector3Array()
	var lines := PackedVector3Array()
	for id in bodies:
		places.append_array(bodies[id]["places"])
		normals.append_array(bodies[id]["normals"])
		lines.append_array(bodies[id]["lines"])
	_all.mesh = surface(places, normals)
	_edges.mesh = line_surface(lines)
	_pairs = lines
	box = _all.mesh.get_aabb() if _all.mesh != null else AABB()
	_light()
	drawn.emit()


static func surface(places: PackedVector3Array, normals: PackedVector3Array) -> ArrayMesh:
	if places.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = places
	arrays[Mesh.ARRAY_NORMAL] = normals
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
	return m


static func line_surface(ends: PackedVector3Array) -> ArrayMesh:
	if ends.is_empty():
		return null
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = ends
	var m := ArrayMesh.new()
	m.add_surface_from_arrays(Mesh.PRIMITIVE_LINES, arrays)
	return m


func light(ids: Array) -> void:
	## `ids`: of bodies. A body that a later cut made of a member lights with the member.
	if ids != lit:
		lit = ids.duplicate()
		_light()


func _light() -> void:
	var places := PackedVector3Array()
	var normals := PackedVector3Array()
	for id in bodies:
		if lit.has(Cutlist.whole(id)) or lit.has(id):
			places.append_array(bodies[id]["places"])
			normals.append_array(bodies[id]["normals"])
	_lit.mesh = surface(places, normals)


func shape() -> Mesh:
	## What is drawn now, for whoever draws it a second time (frame_in_world.gd).
	return _all.mesh


func edges_shape() -> Mesh:
	return _edges.mesh


func edge_pairs() -> PackedVector3Array:
	## The ends of the members' edges, in the part's mm.
	return _pairs


func lit_shape() -> Mesh:
	return _lit.mesh


func set_faces(on: bool) -> void:
	## Off for a view with edges only (view_modes.gd). The edges always show: how a joint is made is hard to see without them.
	_all.visible = on
