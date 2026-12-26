extends RefCounted
## 3D sketch: lines, points and rings as one mesh. Everything faces the eye and has its width in world metres: the shader does that, so nothing is built again when
## the part is turned or scaled. Places are in the sketch's mm.

const SHADER := preload("res://shaders/sketch3d_strokes.gdshader")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
const ClipGlobals := preload("res://scripts/clip_globals.gd")
const FORMAT := Mesh.ARRAY_CUSTOM_RGBA_FLOAT << Mesh.ARRAY_FORMAT_CUSTOM0_SHIFT
const CORNERS := [Vector2(-1, -1), Vector2(1, -1), Vector2(1, 1), Vector2(-1, 1)]

var _places := PackedVector3Array()
var _colours := PackedColorArray()
var _uv := PackedVector2Array()
var _uv2 := PackedVector2Array()
var _custom := PackedFloat32Array()
var _indices := PackedInt32Array()


static func material(behind := true, priority := 2, lift := 0.0) -> ShaderMaterial:
	## `behind`: what is behind the part shows through it, fainter. `lift`: metres towards the eye, for what lies over something else at the same place.
	ClipGlobals.ensure()
	var m := ShaderMaterial.new()
	m.shader = SHADER
	m.render_priority = priority
	m.set_shader_parameter("edge", Feel.EDGE)
	m.set_shader_parameter("lift", lift)
	if behind:
		var through := ShaderMaterial.new()
		through.shader = preload("res://shaders/sketch3d_strokes_behind.gdshader")
		through.render_priority = priority - 1
		through.set_shader_parameter("edge", Feel.EDGE)
		through.set_shader_parameter("fade", Feel.BEHIND)
		m.next_pass = through
	return m


func is_empty() -> bool:
	return _places.is_empty()


func line(a: Vector3, b: Vector3, colour: Color, width: float, dash := 0.0) -> void:
	## `dash`: metres, and as much between them; 0 for a whole line.
	var way := b - a
	var long := way.length()
	if long <= 1e-6:
		return
	way /= long
	var n := _places.size()
	for i in 4:
		var at_b := i >= 2
		_places.append(b if at_b else a)
		_colours.append(colour)
		_uv.append(Vector2(CORNERS[i].x, long if at_b else 0.0))
		_uv2.append(Vector2(dash, 0.0))
		_custom.append_array([way.x, way.y, way.z, width])
	_indices.append_array([n, n + 1, n + 2, n, n + 2, n + 3])


func path(places: Array, colour: Color, width: float, dash := 0.0) -> void:
	for i in range(1, places.size()):
		line(places[i - 1], places[i], colour, width, dash)


func disc(at: Vector3, colour: Color, radius: float) -> void:
	_round(at, colour, radius, 1.0)


func ring(at: Vector3, colour: Color, radius: float) -> void:
	_round(at, colour, radius, 2.0)


func _round(at: Vector3, colour: Color, radius: float, kind: float) -> void:
	var n := _places.size()
	for corner in CORNERS:
		_places.append(at)
		_colours.append(colour)
		_uv.append(corner)
		_uv2.append(Vector2(0.0, kind))
		_custom.append_array([0.0, 0.0, 0.0, radius])
	_indices.append_array([n, n + 1, n + 2, n, n + 2, n + 3])


func put_in(node: MeshInstance3D) -> void:
	## One surface, or none.
	if is_empty():
		node.mesh = null
		node.visible = false
		return
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = _places
	arrays[Mesh.ARRAY_COLOR] = _colours
	arrays[Mesh.ARRAY_TEX_UV] = _uv
	arrays[Mesh.ARRAY_TEX_UV2] = _uv2
	arrays[Mesh.ARRAY_CUSTOM0] = _custom
	arrays[Mesh.ARRAY_INDEX] = _indices
	var mesh := ArrayMesh.new()
	mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, arrays, [], {}, FORMAT)
	node.mesh = mesh
	node.visible = true


static func node(called: String, with: Material) -> MeshInstance3D:
	var n := MeshInstance3D.new()
	n.name = called
	n.material_override = with
	n.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	n.extra_cull_margin = 16.0 # (a flat sketch has a box without thickness, and the widths are only known to the shader)
	return n
