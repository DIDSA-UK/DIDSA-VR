extends RefCounted
## The meshes of bodies as the server sends them (`POST .../mesh`, `.../joint-options`), made ready to be drawn. Nothing here touches the scene: cad_api.gd runs it in
## another thread. Read, a mesh is {places, normals, lines}: a place and a normal for each corner of each triangle, so that the bodies of one drawing are joined by
## appending, and the ends of the pieces of its edges. All in mm.

const ACROSS := [0, 2, 1] ## the server's triangles go round the other way


static func of(mesh: Dictionary) -> Dictionary:
	var places := PackedVector3Array()
	var normals := PackedVector3Array()
	var corners: Array = mesh["vertices"].map(_vec)
	var facing: Array = mesh["normals"].map(_vec)
	var triangles: Array = mesh["triangle_indices"]
	places.resize(triangles.size() * 3)
	normals.resize(triangles.size() * 3)
	var at := 0
	for t in triangles:
		for k in ACROSS:
			var i := int(t[k])
			places[at] = corners[i]
			normals[at] = facing[i]
			at += 1
	var lines := PackedVector3Array()
	var flat := PackedFloat32Array(mesh.get("edges", []))
	lines.resize(flat.size() / 3)
	for i in lines.size():
		lines[i] = Vector3(flat[i * 3], flat[i * 3 + 1], flat[i * 3 + 2])
	return {"places": places, "normals": normals, "lines": lines}


static func _vec(v: Array) -> Vector3:
	return Vector3(v[0], v[1], v[2])


static func of_bodies(json: Variant) -> Array:
	## [{body_id, key, mesh}], `mesh` null for one that is known.
	return json.map(func(b: Dictionary) -> Dictionary: return {"body_id": str(b["body_id"]), "key": str(b["mesh_key"]), "mesh": of(b["mesh"]) if b.get("mesh") is Dictionary else null})


static func of_options(json: Variant) -> Array:
	for option in json:
		for b in option["bodies"]:
			b["mesh"] = of(b["mesh"])
	return json
