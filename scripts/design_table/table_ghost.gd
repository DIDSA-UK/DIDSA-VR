extends RefCounted
## What is SELECTED on the BUILD tab and HIDDEN, drawn see-through on the table's copy, in the selection's orange (face_highlight.gd's second pick colour) but fainter:
##   * a hidden body, surface or curve (or the feature that made it): its faces and its CAD edges. The copy's own mesh leaves hidden bodies out, so they are read from the
##     arena's node (`table.seated`), which always holds the whole part in the same frame (while something is rolled back: from
##     that state of the part, fetched with nothing left out);
##   * a hidden sketch: its curves (`editor.rest_sketches` reads every sketch, shown or not);
##   * a hidden made plane, reference plane, origin point or axis: its own marker (plane_markers.gd / origin_axes.gd `set_ghost`).
## Drawn only: nothing here can be pointed at or picked. The world's hidden parts have their own (scripts/hidden_selection.gd).

const AtRest3D := preload("res://scripts/design_table/sketch3d/at_rest.gd")
const FaceHighlight := preload("res://scripts/face_highlight.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const LightShader := preload("res://shaders/tree_light_clip.gdshader") ## (one-sided, so a body does not count twice)
const RoomClip := preload("res://scripts/room/room_clip.gd")

const FACE_ALPHA := 0.2
const STATES := ["pick_plane", "idle"] ## a tool that picks on the part, or an open sketch, has its own picture

var _table
var _nodes: Array = []
var _lines := PackedVector3Array() ## what the see-through lines go along, as pairs of ends
var _signature := ""
var _rolled := {} ## the rolled-back part with nothing hidden, as _source() gives it (empty until it is here)
var _rolled_path := "" ## what _rolled is (being) read for
var _face_material: ShaderMaterial
var _line_material: ShaderMaterial


func setup(table) -> void:
	_table = table
	var c: Color = FaceHighlight.PICK_COLOURS[1]
	_face_material = ShaderMaterial.new()
	_face_material.shader = LightShader
	_face_material.set_shader_parameter("grow_m", 0.0)
	_face_material.set_shader_parameter("colour", Color(c.r, c.g, c.b, FACE_ALPHA))
	_face_material.render_priority = 3
	_line_material = ShaderMaterial.new()
	_line_material.shader = FaceHighlight.ClipShader
	_line_material.set_shader_parameter("colour", Color(c.r, c.g, c.b, FaceHighlight.LINE_ALPHA))
	_line_material.render_priority = 4


func nodes() -> Array:
	return _nodes.filter(func(n) -> bool: return is_instance_valid(n) and not n.is_queued_for_deletion())


func sync() -> void:
	## Draws what the selection asks for now. Cheap when nothing changed: called whenever the selection, a hide state or the shape may have.
	var editor = _table.editor
	var build = _table.build
	var copy: MeshInstance3D = _table.table_copy
	var on: bool = copy != null and is_instance_valid(copy) and build.selection_lit and editor.session == null and not editor.sketch3d.is_open() and not editor.frame.is_open() and editor.state in STATES
	var plane := ""
	var origin := ""
	var feature_id := ""
	var only_body := ""
	if on and build.selected_origin != "":
		var item: String = build.selected_origin
		if item in ["xy", "xz", "yz"]:
			plane = item.to_upper()
		else:
			origin = item
	elif on:
		only_body = build.selected_body
		feature_id = BuildTree.base_id(only_body) if only_body != "" else build.selected_id
		if feature_id == "" or not build.is_hidden(feature_id) or build.is_rolled_back(feature_id):
			feature_id = ""
		elif str(build.row(feature_id).get("type", "")) == "create_plane":
			plane = "plane:%s" % feature_id
			feature_id = ""
	if editor.markers != null and is_instance_valid(editor.markers):
		editor.markers.set_ghost(plane)
	if editor.origin_axes != null and is_instance_valid(editor.origin_axes):
		editor.origin_axes.set_ghost(origin)
	var signature := ""
	var source := {}
	if feature_id != "":
		var sketches = editor.rest_sketches
		if not str(build.row(feature_id).get("type", "")) in ["sketch", "sketch_3d"]:
			source = _source()
		signature = "%s|%s|%d|%d|%d|%d" % [feature_id, only_body, copy.get_instance_id(), (source["mesh"] as Mesh).get_instance_id() if not source.is_empty() else 0,
			sketches.get_instance_id() if sketches != null and is_instance_valid(sketches) else 0,
			hash(build.row(feature_id).get("state"))] # (a 3D sketch is drawn from its row)
	if signature == _signature and nodes().size() == _nodes.size():
		return
	_signature = signature
	for n in nodes():
		n.queue_free()
	_nodes.clear()
	if feature_id == "":
		return
	if str(build.row(feature_id).get("type", "")) == "sketch":
		_add_sketch(copy, feature_id)
	elif str(build.row(feature_id).get("type", "")) == "sketch_3d":
		_add_lines(copy, AtRest3D.segments_of(build.row(feature_id)))
	else:
		_add_bodies(copy, source, feature_id, only_body)


func _add_sketch(copy: MeshInstance3D, feature_id: String) -> void:
	var sketches = _table.editor.rest_sketches
	if sketches == null or not is_instance_valid(sketches):
		return # (still being read: sync_rest_sketches calls again)
	var points := PackedVector3Array()
	for c in sketches.curves:
		if str(c["sketch_feature_id"]) == feature_id:
			points.append_array(c["points"])
	_add_lines(copy, points)


func _source() -> Dictionary:
	## The part with what is hidden left in: {mesh, body_ids, topology}, empty if there is none (yet). The arena's part has the whole history,
	## so while something is rolled back the picture of that state is fetched (once per state), and sync() runs again when it is here.
	var seated: MeshInstance3D = _table.seated
	if seated == null or not is_instance_valid(seated) or seated.mesh == null or bool(seated.get_meta("blank", false)):
		return {}
	if _table.build.rollback_excluded().is_empty():
		_rolled_path = ""
		_rolled = {}
		return HiddenBodies.whole_of(seated)
	var path := "%d %s" % [seated.mesh.get_instance_id(), _table.editor.rolled_back_glb_path()]
	if path != _rolled_path:
		_rolled_path = path
		_rolled = {}
		_fetch_rolled(path, _table.editor.rolled_back_glb_path())
	return _rolled


func _fetch_rolled(key: String, path: String) -> void:
	var api = _table.editor.api
	if api == null:
		return
	var fetched: Dictionary = await api.fetch_bytes(path)
	if _rolled_path != key:
		return # rolled somewhere else, or edited, meanwhile
	var parsed: Dictionary = _table._main.mesh_from_glb(fetched["bytes"]) if fetched["ok"] else {"ok": false}
	if not parsed["ok"]:
		_rolled_path = "" # (asked again the next time something changes)
		_table.set_status("Couldn't show the hidden body as it is rolled back: %s" % str(fetched.get("error", "") if not fetched["ok"] else "the picture could not be read."))
		return
	if parsed["mesh"] == null:
		return
	_rolled = HiddenBodies.whole_in(parsed["mesh"], parsed["metas"])
	sync()


func _add_bodies(copy: MeshInstance3D, source: Dictionary, feature_id: String, only_body: String) -> void:
	if source.is_empty():
		return
	var source_mesh: Mesh = source["mesh"]
	var mine := func(body: String) -> bool: return body == only_body if only_body != "" else BuildTree.base_id(body) == feature_id
	var ids: Array = source["body_ids"]
	if not ids.is_empty():
		var known := {} # (a body has many triangles: the question is asked once per body)
		var corners := source_mesh.get_faces()
		var vertices := PackedVector3Array()
		var normals := PackedVector3Array()
		for t in mini(ids.size(), corners.size() / 3):
			var id := str(ids[t])
			if not known.has(id):
				known[id] = mine.call(id)
			if not known[id]:
				continue
			var a := corners[t * 3]
			var b := corners[t * 3 + 1]
			var c := corners[t * 3 + 2]
			var n := (c - a).cross(b - a).normalized()
			vertices.append_array([a, b, c])
			normals.append_array([n, n, n])
		if not vertices.is_empty():
			var arrays := []
			arrays.resize(Mesh.ARRAY_MAX)
			arrays[Mesh.ARRAY_VERTEX] = vertices
			arrays[Mesh.ARRAY_NORMAL] = normals
			var mesh := ArrayMesh.new()
			mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays)
			_attach(copy, "HiddenFaces", mesh, _face_material)
	var topology: Dictionary = source["topology"]
	if not topology.is_empty():
		var points := PackedVector3Array()
		for body in topology:
			if mine.call(str(body)):
				var edges: Dictionary = (topology[body] as Dictionary).get("edges", {})
				for index in edges:
					points.append_array(edges[index])
		_add_lines(copy, points)


func refit() -> void:
	## The part was scaled: the lines are made again as thick as they were.
	for n in nodes():
		if str(n.name).begins_with("HiddenLines"):
			n.mesh = _tubes(_table.table_copy, _lines)


static func _tubes(copy: MeshInstance3D, points: PackedVector3Array) -> ArrayMesh:
	var scale_x: float = maxf(copy.global_transform.basis.get_scale().x, 0.000001)
	return FaceHighlight.tube_mesh(points, FaceHighlight.EDGE_RADIUS * 0.6 / scale_x) # (thinner than a picked edge: a whole outline is a lot of them)


func _add_lines(copy: MeshInstance3D, points: PackedVector3Array) -> void:
	_lines = points
	var mesh := _tubes(copy, points)
	if mesh != null:
		_attach(copy, "HiddenLines", mesh, _line_material)


func _attach(copy: MeshInstance3D, node_name: String, mesh: Mesh, material: ShaderMaterial) -> void:
	var node := MeshInstance3D.new()
	node.name = node_name
	node.mesh = mesh
	node.material_override = material
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	node.set_meta("highlight_kind", "hidden") # (room_clip.gd keeps its room slot with the copy's)
	copy.add_child(node)
	RoomClip.sync_node(copy, node)
	_nodes.append(node)
