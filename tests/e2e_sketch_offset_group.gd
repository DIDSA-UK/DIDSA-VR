extends SceneTree
## Talks to a real backend, same caveat as the other e2e_*.gd tests (LOCAL ONLY, never against a shared backend; tools/start_backend.sh): W1c of DIDSA-CAD
## docs/bug-report-2026-12-16-plan.md on a real sketch (a new part, a sketch on XY). Needs a DIDSA-CAD backend with W1a (linked offset, PR #476).
##   * The Offset tool (`offset_entity`) makes a LINKED offset: the backend holds one group, the session reads it, and it is ONE dimension label (`D<n> Offset`).
##   * The label's distance is edited with the dimension editor's own call (`edit_dimension`): the backend's group distance changes AND the offset line really moves (the
##     perpendicular distance of its end to the source is the new value); Undo puts the old one back; a leading minus puts the offset on the other side.
##   * The group survives the client's other work: another line drawn and dimensioned, the sketch's export and a PUT .../state of that export (the undo path: the
##     export text goes back unchanged), and a reload of the session from the backend.
##   * Delete on the label dissolves the link (the geometry stays), and Undo brings the link back with its distance.
## NOT checked here: the look on a headset, the laser / number pad route to `edit_dimension` (tests/design_table_logic.gd-style, headless).
## Run: "$GODOT" --headless --path . --script res://tests/e2e_sketch_offset_group.gd
## Needs secrets.cfg to point at a running backend (a throwaway CAD_API_KEY, see docs/status.md "How this has been worked on").

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")

var main
var table
var ed
var s
var failures := 0


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func wait_for(pred: Callable, frames := 900) -> bool:
	for i in frames:
		if pred.call():
			return true
		await process_frame
	return false


func backend_groups() -> Array:
	var r: Dictionary = await s.api.call(HTTPClient.METHOD_GET, "/sketch/sketches/" + s.sketch_id + "/offset-groups", null)
	return r["json"] if r["ok"] and r["json"] is Array else []


func line(a: Vector2, b: Vector2) -> String:
	s.set_tool("line")
	await s.tap({"uv": a})
	var before: Array = s.lines.keys()
	await s.tap({"uv": b})
	s.finish_chain()
	for id in s.lines:
		if not before.has(id):
			return id
	return ""


func fresh() -> void:
	await main.new_assembly()
	await table.new_part()
	await wait_for(func() -> bool: return ed.state == "pick_plane")
	await ed.begin_sketch({"fixed": "XY"})
	s = ed.session


func gap(source: String, offset: String) -> float:
	## The signed perpendicular distance of the offset Line's first end from the source Line (as the sheet shows them now).
	var a: Vector2 = s.points[str(s.lines[source]["a"])]
	var b: Vector2 = s.points[str(s.lines[source]["b"])]
	var p: Vector2 = s.points[str(s.lines[offset]["a"])]
	var d := (b - a).normalized()
	return d.cross(p - a)


func offset_line_of(source: String) -> String:
	var groups: Array = s.offset_groups.values()
	if groups.is_empty():
		return ""
	var members: Array = groups[0]["offset_entity_ids"]
	return str(members[0]) if not members.is_empty() else ""


func _initialize() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg, this test needs a running local backend, see tests/README.md")
		quit()
		return
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	UiFeedback.reduce_motion = true
	var origin: XROrigin3D = main.get_node("XROrigin3D")
	origin.get_node("XRCamera3D").position = Vector3(0, 1.6, 0)
	main.assembly_root.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0, 1.0, -1.0))
	var url := str(cfg.get_value("backend", "url"))
	var key := str(cfg.get_value("backend", "api_key"))
	main.backend_url = url
	main.api_key = key
	table = main.design_table
	table.configure_backend(url, key)
	table.surface.settle_seconds = 0.0
	ed = table.editor

	await fresh()
	_check(s != null and s.is_open(), "a sketch opens on XY")
	var l1: String = await line(Vector2(0, 0), Vector2(40, 0))
	var made: Dictionary = await s.offset_entity({"kind": "line", "id": l1}, 6.0)
	_check(bool(made["ok"]), "the Offset tool offsets the Line by 6: " + str(made.get("message", "")))
	_check(s.offset_groups.size() == 1, "the session holds ONE offset group (%d)" % s.offset_groups.size())
	var gid: String = str(s.offset_groups.keys()[0]) if not s.offset_groups.is_empty() else ""
	var rows: Array = await backend_groups()
	_check(rows.size() == 1 and str(rows[0]["id"]) == gid and absf(absf(float(rows[0]["distance"])) - 6.0) < 1e-6, "...and so does the backend (GET .../offset-groups), at 6")
	var l2: String = offset_line_of(l1)
	_check(l2 != "" and absf(absf(gap(l1, l2)) - 6.0) < 1e-3, "the offset Line stands 6 from its source (%.3f)" % (gap(l1, l2) if l2 != "" else 0.0))
	var item: Dictionary = {}
	for it in s.dimension_items():
		if str(it["id"]) == gid:
			item = it
	_check(not item.is_empty() and str(item["text"]) == "6" and s.name_of("dimension", gid).contains("Offset"), "ONE label shows the distance: %s (%s)" % [str(item.get("text", "")), s.name_of("dimension", gid)])
	# the Offset tool's own Undo takes the Line away AND with it the group (a member deleted dissolves it), then the same offset is made again
	await s.undo()
	rows = await backend_groups()
	_check(rows.is_empty() and s.offset_groups.is_empty() and s.lines.size() == 1, "Undo of the Offset leaves no group and no offset Line (%d Lines)" % s.lines.size())
	made = await s.offset_entity({"kind": "line", "id": l1}, 6.0)
	rows = await backend_groups()
	gid = str(rows[0]["id"]) if not rows.is_empty() else ""
	l2 = offset_line_of(l1)
	_check(bool(made["ok"]) and rows.size() == 1 and l2 != "", "...and the offset is made again")
	var plus: bool = float(rows[0]["distance"]) > 0.0 if not rows.is_empty() else true
	var side0: float = signf(gap(l1, l2)) if l2 != "" else 1.0

	# --- the label's value, edited with the dimension editor's call
	s.toggle_annotation("dimension", gid)
	var edited: Dictionary = await s.edit_dimension(gid, 9.0)
	rows = await backend_groups()
	_check(bool(edited["ok"]) and str(edited["message"]) == "" and rows.size() == 1 and absf(absf(float(rows[0]["distance"])) - 9.0) < 1e-6 and (float(rows[0]["distance"]) > 0.0) == plus,
		"typing 9 sets the group's distance to 9 on the same side: " + str(edited.get("message", "")))
	_check(absf(absf(gap(l1, l2)) - 9.0) < 1e-3 and signf(gap(l1, l2)) == side0, "...and the offset Line really moved: it stands 9 from the source, on the same side (%.3f)" % gap(l1, l2))
	_check(str(s.dimension_value(gid)["value"]) == "9.0" or absf(float(s.dimension_value(gid)["value"]) - 9.0) < 1e-6, "...the label reads 9")
	await s.undo()
	rows = await backend_groups()
	_check(rows.size() == 1 and absf(absf(float(rows[0]["distance"])) - 6.0) < 1e-6 and absf(absf(gap(l1, l2)) - 6.0) < 1e-3, "Undo puts the 6 back, the Line with it")
	var flipped: Dictionary = await s.edit_dimension(gid, -4.0)
	rows = await backend_groups()
	_check(bool(flipped["ok"]) and rows.size() == 1 and absf(absf(float(rows[0]["distance"])) - 4.0) < 1e-6 and (float(rows[0]["distance"]) > 0.0) != plus, "typing -4 puts the offset on the other side: the distance's sign flips, size 4")
	_check(absf(absf(gap(l1, l2)) - 4.0) < 1e-3 and signf(gap(l1, l2)) == -side0, "...the Line crossed to the other side of its source (%.3f)" % gap(l1, l2))
	await s.undo()
	var zero: Dictionary = await s.edit_dimension(gid, 0.0)
	_check(not bool(zero["ok"]), "zero is refused")

	# --- the group survives other work and the undo snapshot path
	var l3: String = await line(Vector2(0, 30), Vector2(25, 45))
	s.set_tool("dimension")
	s.clear_selection()
	await s.select({"kind": "line", "id": l3})
	var dimmed: Dictionary = await s.confirm_ghost("length", 30.0)
	var dimmed_id := ""
	for cid in s.constraints:
		if str(s.constraints[cid].get("type", "")) == "distance" and absf(float(s.constraints[cid].get("distance", 0.0)) - 30.0) < 1e-6:
			dimmed_id = str(cid)
	rows = await backend_groups()
	_check(bool(dimmed["ok"]) and rows.size() == 1 and str(rows[0]["id"]) == gid, "another line drawn and dimensioned: the group is still there")
	var exported: Dictionary = await s.api.call(HTTPClient.METHOD_GET, "/sketch/sketches/" + s.sketch_id + "/export", null)
	var snapshot := str(exported.get("text", "")) if exported["ok"] else "" # the answer's own text, as the session's Delete takes it
	_check(snapshot != "" and (exported["json"] as Dictionary).get("offset_groups", []).size() == 1, "the sketch's export carries the group")
	var put: Dictionary = await s.api.call(HTTPClient.METHOD_PUT, "/sketch/sketches/" + s.sketch_id + "/state", snapshot)
	rows = await backend_groups()
	_check(bool(put["ok"]) and rows.size() == 1 and str(rows[0]["id"]) == gid and absf(absf(float(rows[0]["distance"])) - 6.0) < 1e-6, "that export put back (PUT .../state, the undo path) keeps the group: %s" % str(put.get("error", "")))
	await s.refresh(true)
	_check(s.offset_groups.has(gid) and s.dimension_items().any(func(i): return str(i["id"]) == gid), "a reload of the session reads the group and draws its label")

	# --- Delete on the label dissolves the link; Undo brings it back
	var numbers_before := {gid: s.number_of(gid), dimmed_id: s.number_of(dimmed_id)}
	s.toggle_annotation("dimension", gid)
	var lines_before: int = s.lines.size()
	var gone: Dictionary = await s.delete_annotations()
	rows = await backend_groups()
	_check(bool(gone["ok"]) and rows.is_empty() and s.offset_groups.is_empty() and s.lines.size() == lines_before, "Delete on the label dissolves the group; the Lines stay (%d)" % s.lines.size())
	await s.undo()
	rows = await backend_groups()
	_check(rows.size() == 1 and str(rows[0]["id"]) == gid and absf(absf(float(rows[0]["distance"])) - 6.0) < 1e-6 and s.offset_groups.has(gid), "Undo brings the link back, at 6 and with the same id")
	_check(absf(absf(gap(l1, l2)) - 6.0) < 1e-3, "...with the geometry where it was")
	_check(numbers_before[gid] > 0 and s.number_of(gid) == numbers_before[gid] and s.number_of(dimmed_id) == numbers_before[dimmed_id], "...and every dimension's number as it was (D%d, D%d): the snapshot went back as text, its integers intact" % [s.number_of(gid), s.number_of(dimmed_id)])

	print("SMOKE offset group e2e failures: ", failures)
	quit(1 if failures > 0 else 0)
