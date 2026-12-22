extends RefCounted
## What is SELECTED on the BUILD tab and HIDDEN, drawn see-through on the table's copy, in the selection's orange (face_highlight.gd's second pick colour) but fainter:
##   * a hidden body, surface or curve (or the feature that made it): its faces and its CAD edges. The copy's own mesh leaves hidden bodies out, so they are read from the
##     arena's node (`table.seated`), which always holds the whole part in the same frame;
##   * a hidden sketch: its curves (`editor.rest_sketches` reads every sketch, shown or not);
##   * a hidden made plane, reference plane, origin point or axis: its own marker (plane_markers.gd / origin_axes.gd `set_ghost`).
## Drawn only: nothing here can be pointed at or picked. The world's hidden parts have their own (scripts/hidden_selection.gd).

const FaceHighlight := preload("res://scripts/face_highlight.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const LightShader := preload("res://shaders/tree_light_clip.gdshader") ## (one-sided, so a body does not count twice)
const RoomClip := preload("res://scripts/room/room_clip.gd")

const FACE_ALPHA := 0.2
const STATES := ["pick_plane", "idle"] ## a tool or an open sketch has its own picture

var _table
var _nodes: Array = []
var _signature := ""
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
	var on: bool = copy != null and is_instance_valid(copy) and build.selection_lit and editor.session == null and editor.state in STATES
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
	if feature_id != "":
		var source: MeshInstance3D = _table.seated
		var sketches = editor.rest_sketches
		signature = "%s|%s|%d|%d|%d" % [feature_id, only_body, copy.get_instance_id(), source.mesh.get_instance_id() if source != null and source.mesh != null else 0,
			sketches.get_instance_id() if sketches != null and is_instance_valid(sketches) else 0]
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
	else:
		_add_bodies(copy, feature_id, only_body)


func _add_sketch(copy: MeshInstance3D, feature_id: String) -> void:
	var sketches = _table.editor.rest_sketches
	if sketches == null or not is_instance_valid(sketches):
		return # (still being read: sync_rest_sketches calls again)
	var points := PackedVector3Array()
	for c in sketches.curves:
		if str(c["sketch_feature_id"]) == feature_id:
			points.append_array(c["points"])
	_add_lines(copy, points)


func _add_bodies(copy: MeshInstance3D, feature_id: String, only_body: String) -> void:
	var source: MeshInstance3D = _table.seated
	if source == null or source.mesh == null or bool(source.get_meta("blank", false)):
		return
	var mine := func(body: String) -> bool: return body == only_body if only_body != "" else BuildTree.base_id(body) == feature_id
	if source.has_meta("body_ids"):
		var ids: Array = source.get_meta("body_ids")
		var known := {} # (a body has many triangles: the question is asked once per body)
		var corners := source.mesh.get_faces()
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
	if source.has_meta("topology"):
		var topology: Dictionary = source.get_meta("topology")
		var points := PackedVector3Array()
		for body in topology:
			if mine.call(str(body)):
				var edges: Dictionary = (topology[body] as Dictionary).get("edges", {})
				for index in edges:
					points.append_array(edges[index])
		_add_lines(copy, points)


func _add_lines(copy: MeshInstance3D, points: PackedVector3Array) -> void:
	var scale_x: float = maxf(copy.global_transform.basis.get_scale().x, 0.000001)
	var mesh := FaceHighlight.tube_mesh(points, FaceHighlight.EDGE_RADIUS * 0.6 / scale_x) # (thinner than a picked edge: a whole outline is a lot of them)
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
