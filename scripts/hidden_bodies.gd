extends RefCounted
## Bodies that are SAVED hidden (the backend's `hidden_feature_ids`, set in the flat app or on the design table's Build tab). The glb is asked for with them in it
## (`include_hidden_bodies`), named in the mesh's `hidden_body_ids`, so they can be shown again or drawn see-through while selected without another file; here they are taken
## out of what is DRAWN. A part node with some bodies hidden has the rest as its own mesh / face_ids / body_ids / topology, so everything that picks, grips, measures or
## outlines it knows only what is there, and the whole part in the meta WHOLE. A part with EVERY body hidden has an empty mesh: nothing to see or touch, but it can still be
## found in the tree and put on the table. A node's `visible` is never this file's business: that is the component's own Hide / Show.
## A part that has only SKETCHES has an empty mesh too: its place and size here are its lines' (world_sketches.gd).

const WorldSketches := preload("res://scripts/world_sketches.gd")

const WHOLE := "whole_part" ## {mesh, face_ids, body_ids, topology}
const PLACEHOLDER := AABB(Vector3.ONE * -50.0, Vector3.ONE * 100.0) ## mm: the size of a part that has nothing in it to give it one
const KEYS := ["face_ids", "body_ids", "topology", WHOLE] ## every meta that goes with a part's mesh


static func whole_of(node: MeshInstance3D) -> Dictionary:
	## The part with nothing hidden: {mesh, face_ids, body_ids, topology}.
	if node.has_meta(WHOLE):
		return node.get_meta(WHOLE)
	return {"mesh": node.mesh, "face_ids": node.get_meta("face_ids", []), "body_ids": node.get_meta("body_ids", []), "topology": node.get_meta("topology", {})}


static func whole_in(mesh: Mesh, metas: Dictionary) -> Dictionary:
	## The same from main.mesh_from_glb()'s answer.
	return metas.get(WHOLE, {"mesh": mesh, "face_ids": metas.get("face_ids", []), "body_ids": metas.get("body_ids", []), "topology": metas.get("topology", {})})


static func shows_nothing(node: Node) -> bool:
	## Every body of the part is hidden, or it has none; and none of its sketches shows.
	return node is MeshInstance3D and (node.has_meta(WHOLE) or bool(node.get_meta("blank", false))) and not WorldSketches.has_faces(node) and not WorldSketches.shown(node)


static func is_out(node: Node) -> bool:
	## Hidden by the file, all of it: it is in the scene to be found, and must not be touched, framed or counted in anything's size.
	return shows_nothing(node) or (node.has_meta("saved_hidden") and not (node as Node3D).visible)


static func box_of(node: MeshInstance3D) -> AABB:
	## The part's bounds with nothing hidden, in its own frame: its place and size stay the same whatever is hidden. One flat sketch has a box without thickness.
	var mesh: Mesh = whole_of(node)["mesh"]
	if mesh != null and mesh.get_surface_count() > 0:
		return mesh.get_aabb()
	var drawn := WorldSketches.of_part(node)
	return drawn.box(true) if drawn != null else PLACEHOLDER


static func place_of(node: MeshInstance3D) -> AABB:
	## Where the part is, in its own frame: the bounds of what it shows, or of the whole of it when it shows nothing (it can still be selected, framed and pointed to).
	if WorldSketches.has_faces(node):
		return node.get_aabb()
	return WorldSketches.of_part(node).box() if WorldSketches.shown(node) else box_of(node)


static func missing_from(node: MeshInstance3D) -> Array:
	## The ids of the bodies that are not drawn now.
	var drawn := {}
	for id in node.get_meta("body_ids", []):
		drawn[id] = true
	var out := {}
	for id in whole_of(node)["body_ids"]:
		if not drawn.has(id):
			out[id] = true
	return out.keys()


static func split(whole: Dictionary, hidden_body_ids: Array) -> Dictionary:
	## {mesh, metas}: what a part node gets with these bodies hidden.
	var hidden := {}
	for id in hidden_body_ids:
		hidden[str(id)] = true
	var body_ids: Array = whole["body_ids"]
	var gone := 0
	for id in body_ids:
		if hidden.has(str(id)):
			gone += 1
	var metas := {}
	if gone == 0:
		if not body_ids.is_empty():
			metas["face_ids"] = whole["face_ids"]
			metas["body_ids"] = body_ids
		if not (whole["topology"] as Dictionary).is_empty():
			metas["topology"] = whole["topology"]
		return {"mesh": whole["mesh"], "metas": metas}
	var kept_faces: Array = []
	var kept_bodies: Array = []
	for t in body_ids.size():
		if not hidden.has(str(body_ids[t])):
			kept_faces.append(whole["face_ids"][t])
			kept_bodies.append(body_ids[t])
	var topology := {}
	for id in whole["topology"]:
		if not hidden.has(str(id)):
			topology[id] = whole["topology"][id]
	metas = {"face_ids": kept_faces, "body_ids": kept_bodies, "topology": topology, WHOLE: whole}
	return {"mesh": _without(whole["mesh"], body_ids, hidden), "metas": metas}


static func _without(mesh: Mesh, body_ids: Array, hidden: Dictionary) -> ArrayMesh:
	## The mesh less the hidden bodies' triangles, surface by surface (one per look: each keeps its material), the triangles in the same order. The vertices are written
	## out again: ones left unused would still count in the mesh's bounds.
	var out := ArrayMesh.new()
	var t := 0
	for s in mesh.get_surface_count():
		var arrays := mesh.surface_get_arrays(s)
		var from: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		var from_normals: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL] if arrays[Mesh.ARRAY_NORMAL] != null else PackedVector3Array()
		var index: PackedInt32Array = arrays[Mesh.ARRAY_INDEX] if arrays[Mesh.ARRAY_INDEX] != null else PackedInt32Array()
		var corners := index.size() if not index.is_empty() else from.size()
		var vertices := PackedVector3Array()
		var normals := PackedVector3Array()
		for i in range(0, corners - 2, 3):
			var keep := t >= body_ids.size() or not hidden.has(str(body_ids[t]))
			t += 1
			if not keep:
				continue
			for k in 3:
				var v := index[i + k] if not index.is_empty() else i + k
				vertices.append(from[v])
				if not from_normals.is_empty():
					normals.append(from_normals[v])
		if vertices.is_empty():
			continue
		var kept := []
		kept.resize(Mesh.ARRAY_MAX)
		kept[Mesh.ARRAY_VERTEX] = vertices
		if not normals.is_empty():
			kept[Mesh.ARRAY_NORMAL] = normals
		out.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, kept)
		out.surface_set_material(out.get_surface_count() - 1, mesh.surface_get_material(s))
	return out


static func put_metas(node: Node, metas: Dictionary) -> void:
	for key in KEYS:
		if metas.has(key):
			node.set_meta(key, metas[key])
		elif node.has_meta(key):
			node.remove_meta(key)


static func bodies_of(whole: Dictionary, feature_ids: Array) -> Array:
	## The ids of the bodies those features made.
	var out := {}
	for id in whole["body_ids"]:
		if not out.has(id) and feature_ids.has(str(id).get_slice("#", 0)):
			out[id] = true
	return out.keys()
