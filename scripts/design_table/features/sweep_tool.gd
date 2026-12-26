extends "res://scripts/design_table/features/feature_tool.gd"
## Sweep: a sketch's closed profile (or one open line chain, as a thin wall) along a path of lines and arcs picked from EARLIER sketches. The profile is
## the open sketch, or (with none open) a visible finished sketch picked in the viewport first. Boss or Cut, solid or thin. The picks are the backend's
## sketch entity refs, in pick order, which is the order of the chain.

const ThinWall := preload("res://scripts/design_table/features/thin_wall.gd")


func _init() -> void:
	id = "sweep"


func _open(ed) -> bool:
	return server_has(ed, "sweep.thin") and ed.has_method("seed_open_chain") and ed.seed_open_chain()


func _thin(ed) -> bool:
	return bool(ed.options.get("sw_thin", false)) or _open(ed)


func options(ed) -> Array:
	var open := _open(ed)
	var list := [
		{"id": "boss", "text": "Boss", "toggle": true, "pressed": bool(ed.options["boss"])},
		{"id": "cut", "text": "Cut", "toggle": true, "pressed": not bool(ed.options["boss"])},
	]
	if server_has(ed, "sweep.thin"):
		list.append({"id": "sw_thin", "text": "Thin wall", "toggle": true, "pressed": _thin(ed), "disabled": open})
		if _thin(ed):
			list.append({"id": "sw_wall", "text": "Wall %.2f mm" % float(ed.options.get("sw_wall", 2.0))})
			list.append_array(ThinWall.buttons("sw_dir_", str(ed.options.get("sw_dir", "outward")), open))
	if ed.has_method("server_has") and not open and ed.picks.profile_count() > 1:
		var used: int = ed.picks.chosen().size()
		list.append({"id": "sw_profiles", "text": "Profiles: all" if used == 0 else "Profiles: %d of %d" % [used, ed.picks.profile_count()], "toggle": true, "pressed": str(ed.picks.kind) == "profiles"})
	list.append({"id": "clear_curves", "text": "Clear"})
	list.append({"id": "apply", "text": "Apply (%d path lines)" % ed.curve_picks.size(), "disabled": not can_apply(ed)})
	if ed.session == null and ed.editing.is_empty():
		list.insert(list.size() - 1, ed.targets_option())
	return list


func handle_option(ed, option_id: String) -> bool:
	match option_id:
		"boss":
			ed.options["boss"] = true
		"cut":
			ed.options["boss"] = false
		"sw_thin":
			ed.options["sw_thin"] = not bool(ed.options.get("sw_thin", false))
		"sw_wall":
			ed.type_option("sw_wall", "Wall thickness (mm)")
		"sw_dir_outward", "sw_dir_inward", "sw_dir_symmetric":
			ed.options["sw_dir"] = option_id.trim_prefix("sw_dir_")
		"sw_profiles":
			ed.picks.start("profiles")
		"clear_curves":
			ed.clear_picks()
		"targets":
			ed.toggle_target_picking()
		_:
			return false
	return true


func on_activated(ed) -> void:
	if ed.activating_edit:
		ed.start_curve_picks(0) # a Build row's Edit loads its own picks; the path can be picked again, the profile sketch stays
		return
	if ed.session == null:
		ed.start_sketch_pick() # no sketch open: pick the profile sketch first, the path lines come next
		return
	if ed.session != null and not ed.session.profile_ok() and not _open(ed):
		ed.table.set_status("The open sketch needs a closed shape to sweep.")
	ed.start_curve_picks(0)
	if ed.has_method("server_has"):
		ed.picks.read_profile()


func can_apply(ed) -> bool:
	return not ed.curve_picks.is_empty() and (ed.seed_ready() or _open(ed) or not ed.editing.is_empty())


func preview_mode() -> String:
	return "eager"


func finishes_sketch() -> bool:
	return true


func request(ed, _extra: Dictionary = {}) -> Dictionary:
	var o: Dictionary = ed.options
	var sketch_feature: String = ed.seed_sketch_id()
	if sketch_feature == "":
		sketch_feature = str(ed.editing.get("original", {}).get("sketch_feature_id", ""))
	var extra := {}
	if _thin(ed):
		extra["thickness"] = float(o.get("sw_wall", 2.0))
		extra["thickness_direction"] = str(o.get("sw_dir", "outward"))
	var profiles: Array = o.get("sw_profiles", [])
	if not profiles.is_empty() and not _open(ed):
		extra["profile_refs"] = profiles.duplicate(true)
	var req: Dictionary = PartFeatures.sweep_request(sketch_feature, ed.curve_refs(), bool(o["boss"]), ed.extrude_targets(), extra)
	if req["ok"] and not ed.editing.is_empty():
		req["edit"] = true
		if o.has("sw_profiles_orig"):
			if profiles == o["sw_profiles_orig"]:
				req["body"].erase("profile_refs")
			else:
				req["body"]["profile_refs"] = profiles.duplicate(true)
	return req


func edits_in_tool() -> bool:
	return true


func patch_keys() -> Array:
	return ["path_refs", "mode", "target_body_ids", "thickness", "thickness_direction", "profile_refs"]


func patch_body(req: Dictionary) -> Dictionary:
	var body: Dictionary = (req["body"] as Dictionary).duplicate()
	body.erase("sketch_feature_id") # a sweep's profile sketch is never revised
	if not body.has("thickness"):
		body["thickness"] = null # (back to solid)
	if not req.get("edit", false) and not body.has("profile_refs"):
		body["profile_refs"] = []
	return body


func load_from_row(ed, row: Dictionary) -> void:
	var o: Dictionary = ed.options
	o["boss"] = str(row.get("mode", "boss")) == "boss"
	o["sw_thin"] = row.get("thickness") != null
	o["sw_wall"] = float(row["thickness"]) if row.get("thickness") != null else 2.0
	o["sw_dir"] = str(row.get("thickness_direction", "outward"))
	o["sw_profiles"] = (row.get("profile_refs", []) as Array).duplicate(true)
	o["sw_profiles_orig"] = (row.get("profile_refs", []) as Array).duplicate(true)
	ed.curve_picks = []
	for ref in row.get("path_refs", []):
		var r: Dictionary = PartFeatures.compact_ref(ref)
		var line_3d := AsPicks3D.line_of(r, ed.table.build.features)
		if not line_3d.is_empty():
			ed.curve_picks.append(line_3d)
			continue
		# `ref` is sent back as it came: a path the flat app made may be a body edge or a curve feature, not a sketch line
		ed.curve_picks.append({"kind": "curve", "ref": r, "sketch_feature_id": "", "sketch_id": str(r.get("sketch_id", "")), "entity_type": str(r.get("entity_type", "")), "entity_id": str(r.get("entity_id", "")), "key": "curve:%s:%s" % [r.get("sketch_id", ""), r.get("entity_id", JSON.stringify(r))]})


func summary(f: Dictionary, _features: Array) -> String:
	var text := "%s along %d path line(s)" % ["Cut" if str(f.get("mode", "boss")) == "cut" else "Boss", (f.get("path_refs", []) as Array).size()]
	return text + (", thin %s mm" % String.num(float(f["thickness"]), 2) if f.get("thickness") != null else "")


func done_text() -> String:
	return "Sweep done."
