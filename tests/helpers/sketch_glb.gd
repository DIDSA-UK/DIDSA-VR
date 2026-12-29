extends RefCounted
## A glb as the server sends it with `include_sketches=true`, made from another (tests/world_sketches.gd and the pictures of it): parts without a body are added and what
## is drawn on the parts is written in.


static func json_of(glb: PackedByteArray) -> Dictionary:
	return JSON.parse_string(glb.slice(20, 20 + glb.decode_u32(12)).get_string_from_utf8())


static func with_json(glb: PackedByteArray, json: Dictionary) -> PackedByteArray:
	var text := JSON.stringify(json).to_utf8_buffer()
	while text.size() % 4 != 0:
		text.append(0x20)
	var rest := glb.slice(20 + glb.decode_u32(12)) if glb.size() > 20 else PackedByteArray()
	var head := PackedByteArray()
	head.resize(20)
	for at in [[0, 0x46546C67], [4, 2], [8, 20 + text.size() + rest.size()], [12, text.size()], [16, 0x4E4F534A]]:
		head.encode_u32(at[0], at[1])
	return head + text + rest


static func line(points: Array) -> Array:
	## [[x, y, z], ...] as the file has them: one flat list.
	var out := []
	for p in points:
		out.append_array([p.x, p.y, p.z] if p is Vector3 else p)
	return out


static func sketch(id: String, lines: Array, hidden := false, is_3d := true) -> Dictionary:
	return {"feature_id": id, "is_3d": is_3d, "hidden": hidden, "lines": lines.map(func(l: Array) -> Array: return line(l))}


static func add(glb: PackedByteArray, drawn: Dictionary, part_of: Dictionary, without_body: Array = []) -> PackedByteArray:
	## `drawn`: part id -> its sketches (sketch()). `part_of`: occurrence id -> part id, for the nodes there are and the new ones. `without_body`: the new ones,
	## [occurrence id, name, [x, y, z] in mm].
	var json := json_of(glb)
	var owner := str((json["nodes"][0].get("extras", {}) as Dictionary).get("owner_part_id", "root"))
	for one in without_body:
		(json["scenes"][0]["nodes"] as Array).append((json["nodes"] as Array).size())
		(json["nodes"] as Array).append({"name": one[1], "translation": one[2], "rotation": [0, 0, 0, 1], "extras": {"owner_part_id": owner, "occurrence_id": one[0], "instance_path": one[0]}})
	for node in json["nodes"]:
		var part := str(part_of.get(str((node["extras"] as Dictionary).get("occurrence_id", "")), ""))
		if drawn.has(part):
			node["extras"]["part_id"] = part
	json["extras"] = {"sketches": drawn}
	return with_json(glb, json)


static func alone(part_id: String, sketches: Array) -> PackedByteArray:
	## A part's own glb when it has no body.
	var node := {"extras": {"owner_part_id": part_id, "occurrence_id": "", "instance_path": ""}}
	var json := {"asset": {"version": "2.0"}, "scene": 0, "scenes": [{"nodes": [0]}], "nodes": [node]}
	if not sketches.is_empty():
		node["extras"]["part_id"] = part_id
		json["extras"] = {"sketches": {part_id: sketches}}
	return with_json(PackedByteArray(), json)


static func only(glb: PackedByteArray, node: int, part_id: String) -> PackedByteArray:
	## A part's own glb, whose body is the one of node `node` in another.
	var json := json_of(glb)
	json["nodes"] = [json["nodes"][node]]
	json["nodes"][0]["extras"] = {"owner_part_id": part_id, "occurrence_id": "", "instance_path": "", "part_id": part_id}
	json["scenes"][0]["nodes"] = [0]
	return with_json(glb, json)
