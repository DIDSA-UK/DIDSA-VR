extends RefCounted
## What the laser is on as a line that can be a member (frame_state.gd says how a line is written), and why something else can not be one. The lines are the curves of
## sketch_picks.gd and sketch3d/as_picks.gd. A sketch's patterned copies are not drawn on the table: they become members with "Whole sketch".

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")

var lines: Array = [] ## every line in view that can be a member, once, each with its places `a` and `b` (mm)
var _of_member := {}


func _init(curves: Array = []) -> void:
	for c in curves:
		var line := of_curve(c)
		if not line.is_empty() and not _of_member.has(line["member"]):
			_of_member[line["member"]] = line
			lines.append(line)


static func of_curve(curve: Dictionary) -> Dictionary:
	## {} for what can not be a member.
	if curve.get("entity_type") != "line" or curve.get("construction", false):
		return {}
	var in_3d: bool = curve.get("in_3d", false)
	var sketch := str(curve["sketch_feature_id"])
	var sketch_id := "" if in_3d else str(curve["sketch_id"])
	var id := str(curve["entity_id"])
	var ends: PackedVector3Array = curve["ends"] if curve.has("ends") else curve["points"]
	return {"key": FrameState.line_key(sketch if in_3d else sketch_id, id), "ref": FrameState.line_ref(sketch, sketch_id, id), "member": FrameState.member_id("%s/%s" % [sketch, id]),
			"sketch": sketch, "sketch_id": sketch_id, "line_id": id, "a": ends[0], "b": ends[ends.size() - 1]}


static func of_edge(body: String, edge: int) -> Dictionary:
	return {"key": FrameState.edge_key(body, edge), "ref": {"edge_ref": {"body_id": body, "shape_type": "edge", "index": edge}}, "body_id": body, "edge": edge}


static func why_not(curve: Dictionary) -> String:
	## For what of_curve gives {} for.
	match str(curve.get("entity_type", "")):
		"line":
			return "A construction line can not be a member"
		"arc", "ellipse_arc":
			return "An arc can not be a member: members are straight"
	return "A curve can not be a member: members are straight"


func of_member(id: String) -> Dictionary:
	## The line in view that is, or would be, the member; {} for one on an edge.
	return _of_member.get(id, {})


func of_sketch(feature_id: String) -> Array:
	return lines.filter(func(l: Dictionary) -> bool: return l["sketch"] == feature_id)


func sketches() -> Array:
	## The sketches with a line that can be a member: [feature id, id of a 2D one or ""] each.
	var out := {}
	for l in lines:
		out[l["sketch"]] = l["sketch_id"]
	return out.keys().map(func(id: String) -> Array: return [id, out[id]])
