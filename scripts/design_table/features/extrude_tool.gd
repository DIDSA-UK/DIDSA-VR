extends "res://scripts/design_table/features/feature_tool.gd"
## Extrude: the open sketch's closed profile (or one open line chain, as a thin wall), as a boss (grows out of a face) or a cut (into the part). It runs
## a typed depth, through all (cuts), or up to a face or plane, along the sketch normal or a picked direction.

const ThinWall := preload("res://scripts/design_table/features/thin_wall.gd")


func _init() -> void:
	id = "extrude"


func _open(ed) -> bool:
	## The sketch has no closed shape but one open line chain: it can only be extruded as a thin wall (Thin is locked on).
	return server_has(ed, "extrude.open_wall") and ed.has_method("seed_open_chain") and ed.seed_open_chain()


func _thin(ed) -> bool:
	return bool(ed.options["ext_thin"]) or _open(ed)


static func _end(o: Dictionary) -> String:
	## Where it stops. Through all is for cuts: a boss goes back to the typed depth.
	var end := str(o.get("ext_end", "distance"))
	return "distance" if end == "through_all" and bool(o["boss"]) else end


static func _along(o: Dictionary) -> Dictionary:
	return o.get("ext_along", {})


func line_button(ed) -> String:
	return "Direction" if server_has(ed, "extrude.direction") else ""


func held_line(ed) -> Dictionary:
	return _along(ed.options)


static func _along_text(ref: Dictionary) -> String:
	if ref.is_empty():
		return "normal"
	if ref.has("fixed_axis"):
		return "%s axis" % str(ref["fixed_axis"]).to_upper()
	if ref.has("sketch_3d_ref"):
		return "3D sketch line"
	return "sketch line" if ref.has("sketch_line_ref") else ("edge" if ref.has("edge_ref") else "face axis")


static func _draft_allowed(o: Dictionary, thin: bool) -> bool:
	return not thin and _end(o) == "distance" and _along(o).is_empty()


func options(ed) -> Array:
	var o: Dictionary = ed.options
	var open := _open(ed)
	var thin := _thin(ed)
	var end := _end(o)
	var draft := bool(o["ext_draft"]) and not open
	var through_both := end == "through_all" and bool(o.get("ext_both", false))
	var picking := str(ed.picks.kind) if ed.has_method("server_has") else ""
	var list := [
		{"id": "boss", "text": "Boss", "toggle": true, "pressed": bool(o["boss"])},
		{"id": "cut", "text": "Cut", "toggle": true, "pressed": not bool(o["boss"])},
		{"id": "flip", "text": "Flip", "toggle": true,
			"pressed": bool(o["flip"]) if end == "distance" else str(o.get("ext_side", "positive")) == "negative",
			"disabled": bool(o["ext_sym"]) if end == "distance" else through_both},
	]
	if end == "distance":
		# ("Both sides" is what an open line's wall calls centred on the line, so the depth's own symmetry takes another name then)
		list.append({"id": "ext_sym", "text": "Symmetric depth" if open else "Both sides", "toggle": true, "pressed": bool(o["ext_sym"])})
	elif end == "through_all":
		list.append({"id": "ext_both", "text": "Both ways", "toggle": true, "pressed": through_both})
	if bool(o["boss"]):
		list.append({"id": "new_body", "text": "New body", "toggle": true, "pressed": bool(o["new_body"])})
	if end == "distance":
		list.append({"id": "depth", "text": "Depth %.2f mm" % float(o["depth"])})
	if server_has(ed, "extrude.end_conditions"):
		list.append({"id": "ext_end_distance", "text": "To depth", "toggle": true, "pressed": end == "distance"})
		if not bool(o["boss"]):
			list.append({"id": "ext_end_through_all", "text": "Through all", "toggle": true, "pressed": end == "through_all", "disabled": draft})
		list.append({"id": "ext_end_up_to_face", "text": "Up to face", "toggle": true, "pressed": end == "up_to_face", "disabled": draft})
		if end == "up_to_face":
			var ref: Dictionary = o.get("ext_end_ref", {})
			var named := "pick" if ref.is_empty() else ("set" if ref.has("face_ref") else "plane")
			list.append({"id": "ext_face", "text": "Face: %s" % named, "toggle": true, "pressed": picking == "end"})
	if server_has(ed, "extrude.direction"):
		list.append({"id": "ext_along", "text": "Direction: %s" % _along_text(_along(o)), "toggle": true, "pressed": picking == "along", "disabled": draft})
		if not _along(o).is_empty():
			list.append({"id": "ext_along_clear", "text": "Use normal"})
	list.append({"id": "ext_thin", "text": "Thin wall", "toggle": true, "pressed": thin, "disabled": draft or open}) # a wall and a draft can't be combined; an open line has no solid
	if thin:
		list.append({"id": "ext_wall", "text": "Wall %.2f mm" % float(o["ext_wall"])})
		list.append_array(ThinWall.buttons("ext_dir_", str(o["ext_dir"]), open))
	if ed.has_method("server_has") and not open and ed.picks.profile_count() > 1:
		var used: int = ed.picks.chosen().size()
		list.append({"id": "ext_profiles", "text": "Profiles: all" if used == 0 else "Profiles: %d of %d" % [used, ed.picks.profile_count()], "toggle": true, "pressed": picking == "profiles"})
	list.append({"id": "ext_draft", "text": "Draft", "toggle": true, "pressed": draft, "disabled": not _draft_allowed(o, thin)})
	if draft:
		list.append({"id": "ext_angle", "text": "Angle %s deg" % ed.BuildTree.number(float(o["ext_angle"]))})
		list.append({"id": "ext_draft_out", "text": "Widen", "toggle": true, "pressed": bool(o["ext_draft_out"])})
	if ed.session == null and ed.editing.is_empty():
		list.append(ed.targets_option()) # a picked sketch: the bodies to fuse into are picked too
	list.append({"id": "apply", "text": "Apply", "disabled": not can_apply(ed)})
	return list


func handle_option(ed, option_id: String) -> bool:
	var o: Dictionary = ed.options
	match option_id:
		"boss":
			o["boss"] = true
		"cut":
			o["boss"] = false
		"flip":
			if _end(o) == "distance":
				o["flip"] = not bool(o["flip"])
			else:
				o["ext_side"] = "positive" if str(o.get("ext_side", "positive")) == "negative" else "negative"
		"new_body":
			o["new_body"] = not bool(o["new_body"])
		"ext_sym":
			o["ext_sym"] = not bool(o["ext_sym"])
		"ext_both":
			o["ext_both"] = not bool(o.get("ext_both", false))
		"ext_end_distance":
			if _end(o) != "distance": # the depth goes the way the end went
				o["flip"] = (str(o.get("ext_side", "positive")) == "positive") != bool(o["boss"])
			o["ext_end"] = "distance"
		"ext_end_through_all", "ext_end_up_to_face":
			var end := option_id.trim_prefix("ext_end_")
			if _end(o) == "distance": # it starts out going the way the depth did
				var sign := (1.0 if bool(o["boss"]) else -1.0) * (-1.0 if bool(o["flip"]) else 1.0)
				o["ext_side"] = "positive" if sign > 0.0 else "negative"
				o["ext_both"] = bool(o["ext_sym"]) and end == "through_all"
			o["ext_end"] = end
			if end == "up_to_face" and (o.get("ext_end_ref", {}) as Dictionary).is_empty():
				ed.picks.start("end")
		"ext_face":
			ed.picks.start("end")
		"ext_along":
			ed.picks.start("along")
		"ext_along_clear":
			o["ext_along"] = {}
		"ext_profiles":
			ed.picks.start("profiles")
		"ext_thin":
			o["ext_thin"] = not bool(o["ext_thin"])
		"ext_draft":
			o["ext_draft"] = not bool(o["ext_draft"])
		"ext_draft_out":
			o["ext_draft_out"] = not bool(o["ext_draft_out"])
		"ext_dir_outward", "ext_dir_inward", "ext_dir_symmetric":
			o["ext_dir"] = option_id.trim_prefix("ext_dir_")
		"targets":
			ed.toggle_target_picking()
		"depth":
			ed.type_option("depth", "Depth (mm)")
		"ext_wall":
			ed.type_option("ext_wall", "Wall thickness (mm)")
		"ext_angle":
			ed.type_option("ext_angle", "Draft angle (degrees, under 90)")
		_:
			return false
	return true


func on_activated(ed) -> void:
	if ed.activating_edit:
		ed.set_state("extrude") # a Build row's Edit loads the feature's own settings; its sketch is not picked again, and a pull on a face starts nothing
		return
	## With a sketch open it is the seed, as ever. With none open the visible finished sketches are offered to the laser instead.
	if ed.session == null:
		ed.start_sketch_pick()
		return
	if not ed.session.profile_ok() and not _open(ed):
		ed.table.set_status("The sketch needs a closed shape to extrude.")
	ed.set_state("extrude")
	if ed.has_method("server_has"):
		ed.picks.read_profile() # not waited for: how many profiles, and whether an open line is left out


func can_apply(ed) -> bool:
	return ed.seed_ready() or _open(ed) or not ed.editing.is_empty()


func finishes_sketch() -> bool:
	return true ## spends the OPEN sketch (the editor only ends one that is open; a picked finished sketch is left to the auto-hide)


func preview_mode() -> String:
	return "eager"


func request(ed, _extra: Dictionary = {}) -> Dictionary:
	if not can_apply(ed):
		return PartFeatures._bad("The sketch needs a closed shape to extrude.")
	var o: Dictionary = ed.options
	var open := _open(ed)
	var end := _end(o)
	var d: Array = ed.extrude_distances()
	var was_end := str(o.get("ext_was_end", "distance")) if not ed.editing.is_empty() else "distance" # the edited feature's end
	var from := float(o.get("ext_was_start", 0.0))
	if was_end != "distance" and not bool(o["ext_sym"]):
		d = [float(d[0]) + from, float(d[1]) + from] # it keeps the start it had
	var extra := {}
	if _thin(ed):
		extra["thickness"] = float(o["ext_wall"]) * (1.0 if open else float(o.get("ext_wall_sign", 1.0)))
		extra["thickness_direction"] = str(o["ext_dir"])
	if bool(o["ext_draft"]) and not open:
		extra["draft_angle"] = float(o["ext_angle"])
		extra["draft_outward"] = bool(o["ext_draft_out"])
	if not _along(o).is_empty():
		extra["direction_ref"] = _along(o).duplicate(true)
	if end != "distance":
		var side := str(o.get("ext_side", "positive"))
		extra["end_type"] = end
		extra["end_side"] = "both" if end == "through_all" and bool(o.get("ext_both", false)) else side
		if end == "up_to_face":
			extra["end_ref"] = (o.get("ext_end_ref", {}) as Dictionary).duplicate(true)
		# The server starts at `start_distance` whichever way it goes, so 0 (the sketch plane), not an end of the depth; `end_distance` is only kept.
		d = [0.0, float(o["depth"]) * (1.0 if side == "positive" else -1.0)]
	var profiles: Array = o.get("ext_profiles", [])
	if not profiles.is_empty() and not open:
		extra["profile_refs"] = profiles.duplicate(true)
	var sketch_feature: String = ed.seed_sketch_id()
	if sketch_feature == "":
		sketch_feature = str(ed.editing.get("original", {}).get("sketch_feature_id", ""))
	var req: Dictionary = PartFeatures.extrude_request(sketch_feature, bool(o["boss"]), d[0], d[1], ed.extrude_targets(), extra)
	if req["ok"] and not ed.editing.is_empty():
		# an edit changes settings, never the profile's sketch or the bodies it was made for, and keeps an odd span (a start offset made in the flat app) unless the depth settings moved
		var body: Dictionary = req["body"]
		req["edit"] = true
		body.erase("sketch_feature_id")
		body.erase("target_body_ids")
		if end != "distance":
			if was_end != "distance":
				body.erase("start_distance")
				body.erase("end_distance")
			else: # from a depth: the end of the old span nearest the sketch plane (a start offset made in the flat app; 0 for a depth that began there or straddled it)
				body["start_distance"] = clampf(0.0, from, maxf(from, float(o.get("ext_was_stop", 0.0))))
				body["end_distance"] = float(body["start_distance"]) + float(d[1]) # (the depth is read back as the gap between the two)
		elif was_end == "distance" and o.get("ext_orig", []) == _span_key(o):
			body.erase("start_distance")
			body.erase("end_distance")
		if o.has("ext_profiles_orig"):
			if profiles == o["ext_profiles_orig"]:
				body.erase("profile_refs")
			else:
				body["profile_refs"] = profiles.duplicate(true) # ([] puts every profile back)
	return req


static func _span_key(o: Dictionary) -> Array:
	## The settings that decide the span, to tell whether an Edit moved them.
	return [bool(o["boss"]), float(o["depth"]), bool(o["flip"]), bool(o["ext_sym"])]


func edits_in_tool() -> bool:
	return true


func patch_keys() -> Array:
	return ["extrude_type", "start_distance", "end_distance", "thickness", "thickness_direction", "draft_angle", "draft_outward",
		"direction_ref", "end_type", "end_side", "end_ref", "profile_refs"]


func patch_body(req: Dictionary) -> Dictionary:
	## Turning a wall, a draft, a direction or an end face OFF is an explicit null (the update route reads an omitted field as "leave it").
	var body: Dictionary = (req["body"] as Dictionary).duplicate()
	for key in ["thickness", "draft_angle", "direction_ref", "end_ref"]:
		if not body.has(key):
			body[key] = null
	if not body.has("end_type"):
		body["end_type"] = "distance"
	if not req.get("edit", false) and not body.has("profile_refs"):
		body["profile_refs"] = [] # (a preview's feature goes back to every profile)
	return body


func load_from_row(ed, row: Dictionary) -> void:
	var o: Dictionary = ed.options
	var start := float(row.get("start_distance", 0.0))
	var end := float(row.get("end_distance", 0.0))
	var boss := str(row.get("extrude_type", "boss")) != "cut"
	var sym := start < 0.0 and is_equal_approx(start, -end)
	var side := str(row.get("end_side", "positive"))
	var end_type := str(row.get("end_type", "distance"))
	if side == "both":
		side = "positive" if boss else "negative"
	o["boss"] = boss
	o["depth"] = end - start
	o["ext_sym"] = sym
	o["flip"] = false if sym else ((end > absf(start)) != boss)
	if end_type != "distance": # the server does not check these two numbers for such an end: a depth to go back to, going the way the end goes
		o["depth"] = absf(end - start) if not is_equal_approx(end, start) else 10.0
		o["ext_sym"] = false
		o["flip"] = (side == "positive") != boss
	o["ext_was_end"] = end_type
	o["ext_was_start"] = start
	o["ext_was_stop"] = end
	var wall: float = float(row["thickness"]) if row.get("thickness") != null else 2.0
	o["ext_thin"] = row.get("thickness") != null
	o["ext_wall"] = absf(wall)
	o["ext_wall_sign"] = -1.0 if wall < 0.0 else 1.0
	o["ext_dir"] = str(row.get("thickness_direction", "outward"))
	o["ext_draft"] = row.get("draft_angle") != null
	o["ext_angle"] = float(row["draft_angle"]) if row.get("draft_angle") != null else 5.0
	o["ext_draft_out"] = bool(row.get("draft_outward", true))
	o["ext_end"] = end_type
	o["ext_both"] = str(row.get("end_side", "positive")) == "both"
	o["ext_side"] = side
	o["ext_end_ref"] = PartFeatures.compact_ref(row["end_ref"]) if row.get("end_ref") is Dictionary else {}
	o["ext_along"] = PartFeatures.compact_ref(row["direction_ref"]) if row.get("direction_ref") is Dictionary else {}
	o["ext_profiles"] = (row.get("profile_refs", []) as Array).duplicate(true)
	o["ext_profiles_orig"] = (row.get("profile_refs", []) as Array).duplicate(true)
	o["ext_orig"] = _span_key(o)


func summary(_f: Dictionary, _features: Array) -> String:
	return "" # the Build row's second line for an extrude is BuildTree.summary's own
