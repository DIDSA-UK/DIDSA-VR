extends "res://scripts/design_table/features/feature_tool.gd"
## Move Body: translate a body by X / Y / Z mm (negative goes the other way) and / or turn it about an axis of the part's Origin (X, Y or Z: a button, or picked in 3D with
## "Pick axis", O5b) or a line of a 3D sketch, picked the same way, optionally leaving a copy behind. A rotation made elsewhere about an edge, a face's axis or a sketch line is kept as it is until another turn is chosen.


const BuildTree := preload("res://scripts/design_table/build_tree.gd")


func _init() -> void:
	id = "move_body"


func options(ed) -> Array:
	var o: Dictionary = ed.options
	var list := [
		{"id": "mb_dx", "text": "X %.2f mm" % float(o["mb_dx"])},
		{"id": "mb_dy", "text": "Y %.2f mm" % float(o["mb_dy"])},
		{"id": "mb_dz", "text": "Z %.2f mm" % float(o["mb_dz"])},
	]
	var kept: Dictionary = o["mb_rot_kept"]
	if kept.has("sketch_3d_ref"):
		list.append({"id": "mb_rot_line", "text": "Turn: 3D sketch line", "toggle": true, "pressed": true, "disabled": true})
	elif not kept.is_empty():
		list.append({"id": "mb_rot_odd", "text": "Turned about an axis made elsewhere (kept)", "toggle": true, "pressed": true, "disabled": true})
	for k in [["", "No turn"], ["x", "Turn X"], ["y", "Turn Y"], ["z", "Turn Z"]]:
		list.append({"id": "mb_rot_" + (k[0] if k[0] != "" else "none"), "text": k[1], "toggle": true, "pressed": kept.is_empty() and str(o["mb_rot_axis"]) == k[0]})
	list.append({"id": "mb_rot_pick", "text": "Pick axis"})
	if str(o["mb_rot_axis"]) != "" or not (o["mb_rot_kept"] as Dictionary).is_empty():
		list.append({"id": "mb_rot_angle", "text": "Angle %s deg" % BuildTree.number(float(o["mb_rot_angle"]))})
	list.append_array([
		{"id": "mb_copy", "text": "Make a copy", "toggle": true, "pressed": bool(o["mb_copy"])},
		{"id": "clear_bodies", "text": "Clear"},
		{"id": "apply", "text": "Apply", "disabled": not can_apply(ed)},
	])
	return list


func handle_option(ed, option_id: String) -> bool:
	match option_id:
		"mb_dx":
			ed.type_option("mb_dx", "Move X (mm)")
		"mb_dy":
			ed.type_option("mb_dy", "Move Y (mm)")
		"mb_dz":
			ed.type_option("mb_dz", "Move Z (mm)")
		"mb_rot_angle":
			ed.type_option("mb_rot_angle", "Angle to turn by (deg, negative the other way)")
		"mb_rot_pick":
			ed.start_origin_pick()
		"mb_copy":
			ed.options["mb_copy"] = not bool(ed.options["mb_copy"])
		"clear_bodies":
			ed.clear_picks()
		_:
			if option_id.begins_with("mb_rot_") and option_id.trim_prefix("mb_rot_") in ["none", "x", "y", "z"]:
				var axis := option_id.trim_prefix("mb_rot_")
				ed.options["mb_rot_axis"] = "" if axis == "none" else axis
				ed.options["mb_rot_kept"] = {}
				ed._refresh_lit()
			else:
				return false
	return true


func on_origin_pick(ed, axis: String) -> void:
	## "Pick axis": the laser took an Origin axis for the turn.
	ed.options["mb_rot_axis"] = axis
	ed.options["mb_rot_kept"] = {}
	ed.table.set_status("Turning about the %s axis. Set the angle, then Apply." % axis.to_upper())


func on_line_pick(ed, axis: Dictionary) -> void:
	ed.options["mb_rot_axis"] = ""
	ed.options["mb_rot_kept"] = axis
	ed.table.set_status("Turning about the line. Set the angle, then Apply.")


func line_button(_ed) -> String:
	return "Pick axis"


func held_line(ed) -> Dictionary:
	return ed.options.get("mb_rot_kept", {})


func on_activated(ed) -> void:
	if not ed.activating_edit:
		ed.options["mb_rot_axis"] = ""
		ed.options["mb_rot_kept"] = {}
	ed.start_body_picks(1)
	ed.table.set_status("Pick the body to move, set X / Y / Z, then Apply.")


func can_apply(ed) -> bool:
	return not ed.bodies.is_empty()


func preview_mode() -> String:
	return "eager"


func _rotation_axis(ed) -> Dictionary:
	if not (ed.options["mb_rot_kept"] as Dictionary).is_empty():
		return ed.options["mb_rot_kept"]
	return {"fixed_axis": str(ed.options["mb_rot_axis"])} if str(ed.options["mb_rot_axis"]) != "" else {}


func request(ed, _extra: Dictionary = {}) -> Dictionary:
	return PartFeatures.move_body_request(str(ed.bodies[0]["body_id"]) if not ed.bodies.is_empty() else "", [ed.options["mb_dx"], ed.options["mb_dy"], ed.options["mb_dz"]], bool(ed.options["mb_copy"]), _rotation_axis(ed), float(ed.options["mb_rot_angle"]))


func edits_in_tool() -> bool:
	return true


func patch_keys() -> Array:
	return ["body_id", "delta", "make_copy", "rotation_axis", "rotation_angle_degrees"]


func patch_body(req: Dictionary) -> Dictionary:
	## "No turn" on a row that had one must take the turn away. The update route ignores what it is not sent AND reads a null as "keep what it has"
	## (DIDSA-CAD `update_move_body_feature`), so the way to say no turn is an angle of 0: the stored axis stays but resolves to no rotation. (An Undo
	## back to a row with no turn sends the row's own `rotation_axis: null, rotation_angle_degrees: 0.0`, the same.)
	var body: Dictionary = (req["body"] as Dictionary).duplicate()
	if not body.has("rotation_axis"):
		body["rotation_angle_degrees"] = 0.0
	return body


func load_from_row(ed, row: Dictionary) -> void:
	var d: Array = row.get("delta", [0, 0, 0])
	ed.options["mb_dx"] = float(d[0])
	ed.options["mb_dy"] = float(d[1])
	ed.options["mb_dz"] = float(d[2])
	ed.options["mb_copy"] = bool(row.get("make_copy", false))
	ed.options["mb_rot_axis"] = ""
	ed.options["mb_rot_kept"] = {}
	var axis: Variant = row.get("rotation_axis")
	if axis is Dictionary:
		if (axis as Dictionary).get("fixed_axis") != null:
			ed.options["mb_rot_axis"] = str(axis["fixed_axis"])
		else:
			ed.options["mb_rot_kept"] = PartFeatures.compact_ref(axis) # (an edge, a face's axis or a sketch line: shown, kept as it is)
		ed.options["mb_rot_angle"] = float(row.get("rotation_angle_degrees", 0.0))
	var b := str(row.get("body_id", ""))
	ed.bodies = [{"kind": "body", "body_id": b, "index": -1, "key": "solid:%s" % b}]


func summary(f: Dictionary, _features: Array) -> String:
	var d: Array = f.get("delta", [0, 0, 0])
	var turn := ""
	if f.get("rotation_axis") is Dictionary:
		turn = ", turned %s deg about %s" % [String.num(float(f.get("rotation_angle_degrees", 0.0)), 2).rstrip("0").rstrip("."), axis_text(f["rotation_axis"])]
	return "by (%s, %s, %s)%s%s" % [d[0], d[1], d[2], turn, ", copy" if bool(f.get("make_copy", false)) else ""]


static func axis_text(ref: Dictionary) -> String:
	## An AxisRef in words (docs/origin-scope.md section 4.2): the Origin's X / Y / Z axis, an edge, a cylinder face's axis or a sketch line.
	if ref.get("fixed_axis") != null:
		return "the %s axis" % str(ref["fixed_axis"]).to_upper()
	if ref.get("edge_ref") != null:
		return "an edge"
	if ref.get("face_ref") != null:
		return "a round face's axis"
	if ref.get("sketch_line_ref") != null:
		return "a sketch line"
	if ref.get("sketch_3d_ref") != null:
		return AsPicks3D.IN_WORDS
	return "an axis"


func done_text() -> String:
	return "Body moved."
