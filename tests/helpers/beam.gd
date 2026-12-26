extends RefCounted
## An I-beam along x from 0 to `length` mm, 100 wide (y) and 200 high (z), with the ids and the edges a part from the server has: something long to look at from
## near on the design table. Its last face (index 13) is the end at x = `length`.

const MeshIdentity := preload("res://scripts/mesh_identity.gd")

const PROFILE := [Vector2(-50, -100), Vector2(50, -100), Vector2(50, -88), Vector2(5, -88), Vector2(5, 88), Vector2(50, 88), Vector2(50, 100), Vector2(-50, 100), Vector2(-50, 88),
	Vector2(-5, 88), Vector2(-5, -88), Vector2(-50, -88)]
const BODY := "beam"
const END_FACE := 13


static func dress(part: MeshInstance3D, length := 6000.0) -> void:
	## Makes `part` the beam.
	var n := PROFILE.size()
	var tool := SurfaceTool.new()
	tool.begin(Mesh.PRIMITIVE_TRIANGLES)
	var face_ids := []
	var at := func(i: int, x: float) -> Vector3: return Vector3(x, PROFILE[i % n].x, PROFILE[i % n].y)
	var face_edges: Array = []
	for i in n: # the sides
		var way: Vector2 = PROFILE[(i + 1) % n] - PROFILE[i]
		_triangle(tool, [at.call(i, 0.0), at.call(i + 1, 0.0), at.call(i + 1, length)], Vector3(0, way.y, -way.x).normalized())
		_triangle(tool, [at.call(i, 0.0), at.call(i + 1, length), at.call(i, length)], Vector3(0, way.y, -way.x).normalized())
		face_ids.append_array([i, i])
		face_edges.append(PackedInt32Array([i, (i + 1) % n, n + i, 2 * n + i]))
	for end in 2:
		var around := Geometry2D.triangulate_polygon(PackedVector2Array(PROFILE))
		for t in around.size() / 3:
			_triangle(tool, range(3).map(func(k: int) -> Vector3: return at.call(around[t * 3 + k], length * end)), Vector3(2.0 * end - 1.0, 0, 0))
			face_ids.append(n + end)
		face_edges.append(PackedInt32Array(range(n).map(func(i: int) -> int: return (end + 1) * n + i)))
	part.mesh = tool.commit()
	var edges := {}
	var kinds := {}
	var vertices := {}
	var vertex_at := {}
	for i in n:
		edges[i] = PackedVector3Array([at.call(i, 0.0), at.call(i, length)])
		for end in 2:
			edges[(end + 1) * n + i] = PackedVector3Array([at.call(i, length * end), at.call(i + 1, length * end)])
			vertices[end * n + i] = at.call(i, length * end)
			vertex_at[MeshIdentity.quantise(at.call(i, length * end))] = end * n + i
	for e in edges:
		kinds[e] = "line"
	part.set_meta("face_ids", face_ids)
	part.set_meta("body_ids", face_ids.map(func(_f: int) -> String: return BODY))
	part.set_meta("topology", {BODY: {"edges": edges, "edge_kinds": kinds, "vertices": vertices, "vertex_at": vertex_at, "face_edges": face_edges,
		"face_kinds": range(n + 2).map(func(_f: int) -> String: return "plane")}})


static func _triangle(tool: SurfaceTool, corners: Array, normal: Vector3) -> void:
	if (corners[1] - corners[0]).cross(corners[2] - corners[0]).dot(normal) > 0.0: # Godot's front is clockwise
		corners = [corners[0], corners[2], corners[1]]
	for c in corners:
		tool.set_normal(normal)
		tool.add_vertex(c)
