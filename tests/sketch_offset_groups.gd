extends SceneTree
## W1c (DIDSA-CAD docs/bug-report-2026-12-16-plan.md, W1 item 6): a sketch's linked offset groups (`offset_groups`) survive what this client does with a sketch, and each
## group is ONE dimension label whose value is edited like any other dimension.
##   * Reading: `offset_groups` on the solve-and-refresh answer is kept (`session.offset_groups`), numbered (`D7`), drawn as one dimension item (a Line: the offset's
##     first end to its source; an Arc / Circle: across the rim), named `D7 Offset 5.00`, and never mixed into `constraints`. An older backend (no key) gives none.
##   * Editing: the label's value is the SIZE; typing a number PATCHes `.../offset-groups/{id}` with the signed distance on the members' own side, a leading minus sends
##     the other side, zero is refused with nothing sent; Undo PATCHes the old signed distance back.
##   * Delete on the label dissolves the group (DELETE `.../offset-groups/{id}`, never a constraint DELETE); Undo is the whole sketch put back (`PUT .../state` with the
##     `/export` text, which carries the groups), so the link comes back.
##   * The Offset tool says `linked: true`.
##   * The file paths: a native file with a sketch holding `offset_groups` keeps them through NativeCompose (compose, to_json, parse_exact), the Save-as-copy remint and the
##     project save's stamp: nothing in this client rebuilds a sketch, so nothing drops a key it does not know.
## Fake backend (tests/helpers/fake_cad.gd `offset_groups`; it moves no geometry). NOT covered here: the real solve (tests/e2e_sketch_offset_group.gd), the look on a headset.
## Run: "$GODOT" --headless --path . --script res://tests/sketch_offset_groups.gd  (see tests/README.md)

const Session := preload("res://scripts/design_table/sketch_session.gd")
const Fake := preload("res://tests/helpers/fake_cad.gd")
const Selection := preload("res://scripts/design_table/sketch_selection.gd")
const NativeCompose := preload("res://scripts/native_compose.gd")
const CloudRemint := preload("res://scripts/cloud/cloud_remint.gd")
const ProjectSave := preload("res://scripts/project_save.gd")
const DIR := "user://sketch_offset_groups_test"

var failures := 0


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func _fake_with_group(distance := 5.0) -> Object:
	## A source Line (0,0)-(40,0), its offset (0,5)-(40,5) and one group of them; an Arc pair and a Circle pair in the same group.
	var fake := Fake.new()
	fake.points["a"] = Vector2(0, 0)
	fake.points["b"] = Vector2(40, 0)
	fake.points["c"] = Vector2(0, distance)
	fake.points["d"] = Vector2(40, distance)
	fake.entities.append({"id": "L1", "type": "line", "start_point_id": "a", "end_point_id": "b", "construction": false})
	fake.entities.append({"id": "L2", "type": "line", "start_point_id": "c", "end_point_id": "d", "construction": false})
	fake.offset_groups["G1"] = {"id": "G1", "number": 7, "source_entity_ids": ["L1"], "offset_entity_ids": ["L2"], "distance": distance, "side": [1], "tangent_point_ids": []}
	return fake


func _session(fake) -> Object:
	var s = Session.new(Callable(fake, "handle"))
	s.owner_part_id = "P"
	await s.open_sketch({"fixed": "XY"})
	return s


func _item(s, id: String) -> Dictionary:
	for it in s.dimension_items():
		if str(it["id"]) == id:
			return it
	return {}


func _calls(fake, verb: String, tail := "") -> Array:
	return fake.calls.filter(func(c): return c[0].begins_with(verb) and c[0].ends_with(tail))


func _reading() -> void:
	var fake := _fake_with_group()
	var s = await _session(fake)
	_check(s.offset_groups.keys() == ["G1"] and absf(float(s.offset_groups["G1"]["distance"]) - 5.0) < 1e-9, "the group is read from the solve-and-refresh answer")
	_check(s.constraints.is_empty() and s.number_of("G1") == 7, "...it is not a constraint, and it carries its D number")
	var item := _item(s, "G1")
	_check(not item.is_empty() and str(item["text"]) == "5" and str((item["spec"] as Dictionary)["kind"]) == "perp", "ONE dimension item for the group, drawn as the offset's end to its source, showing the size (%s)" % str(item.get("text", "")))
	var spec: Dictionary = item.get("spec", {})
	_check((spec["a"] as Vector2).is_equal_approx(Vector2(0, 5)) and (spec["b"] as Vector2).is_equal_approx(Vector2(0, 0)), "...from (0, 5) to its foot on the source (0, 0)")
	_check(s.dimension_value("G1") == {"ok": true, "value": 5.0, "unit": "mm", "kind": "distance"} and s.name_of("dimension", "G1").begins_with("D7 Offset"), "its value reads as a distance and it is named `%s`" % s.name_of("dimension", "G1"))
	_check(s.label_candidate("G1").is_empty(), "the group's label is not draggable (the backend keeps no placement for it): no label hold starts")
	s.toggle_annotation("dimension", "G1")
	_check(s.is_annotation_selected("dimension", "G1") and Selection.annotation_options(s.annotations, [], s).any(func(o): return o["id"] == "edit_value"), "a pull on the label selects it and offers Edit value")
	# a negative stored distance (the other side) still shows its size
	fake.offset_groups["G1"]["distance"] = -5.0
	await s.refresh(false)
	_check(str(_item(s, "G1")["text"]) == "5" and s.dimension_value("G1")["value"] == 5.0, "a group on the other side (distance -5) shows 5: the sign is the side, not the size")
	# an Arc pair and a Circle pair are drawn across the rim
	fake.points["ac"] = Vector2(0, 0)
	fake.points["as1"] = Vector2(10, 0)
	fake.points["ao1"] = Vector2(13, 0)
	fake.entities.append({"id": "A1", "type": "arc", "center_point_id": "ac", "start_point_id": "as1", "end_point_id": "as1", "construction": false})
	fake.entities.append({"id": "A2", "type": "arc", "center_point_id": "ac", "start_point_id": "ao1", "end_point_id": "ao1", "construction": false})
	fake.offset_groups["G2"] = {"id": "G2", "number": 8, "source_entity_ids": ["A1"], "offset_entity_ids": ["A2"], "distance": 3.0, "side": [1], "tangent_point_ids": []}
	fake.points["cp1"] = Vector2(20, 0)
	fake.points["cp2"] = Vector2(26, 0)
	fake.entities.append({"id": "C1", "type": "circle", "center_point_id": "ac", "radius_point_id": "cp1", "construction": false})
	fake.entities.append({"id": "C2", "type": "circle", "center_point_id": "ac", "radius_point_id": "cp2", "construction": false})
	fake.offset_groups["G3"] = {"id": "G3", "number": 9, "source_entity_ids": ["C1"], "offset_entity_ids": ["C2"], "distance": 6.0, "side": [1], "tangent_point_ids": []}
	await s.refresh(true)
	var arc_item := _item(s, "G2")
	var circle_item := _item(s, "G3")
	_check(str((arc_item.get("spec", {}) as Dictionary).get("kind", "")) == "linear" and ((arc_item["spec"]["a"]) as Vector2).is_equal_approx(Vector2(10, 0)) and ((arc_item["spec"]["b"]) as Vector2).is_equal_approx(Vector2(13, 0)) and str(arc_item["text"]) == "3", "an Arc group is one label across the rim (10 -> 13, shows 3)")
	_check(str((circle_item.get("spec", {}) as Dictionary).get("kind", "")) == "linear" and str(circle_item["text"]) == "6", "a Circle group is one label across the rim (shows 6)")
	# a group whose members are not here draws nothing (and does not fail)
	fake.offset_groups["G4"] = {"id": "G4", "number": 10, "source_entity_ids": ["gone"], "offset_entity_ids": ["gone2"], "distance": 1.0, "side": [1], "tangent_point_ids": []}
	await s.refresh(false)
	_check(_item(s, "G4").is_empty() and s.dimension_items().size() == 3, "a group whose members are not in the picture is not drawn")
	# an older backend sends no key: no groups, nothing else changes
	var plain := Fake.new()
	var ps = await _session(plain)
	_check(ps.offset_groups.is_empty() and ps.dimension_items().is_empty(), "an older backend (no `offset_groups`) gives a sketch with none")


func _editing() -> void:
	var fake := _fake_with_group(5.0)
	var s = await _session(fake)
	s.toggle_annotation("dimension", "G1")
	var done: Dictionary = await s.edit_dimension("G1", 8.0)
	var patches := _calls(fake, "PATCH", "/offset-groups/G1")
	_check(bool(done["ok"]) and patches.size() == 1 and absf(float(patches[0][1]["distance"]) - 8.0) < 1e-9 and absf(float(fake.offset_groups["G1"]["distance"]) - 8.0) < 1e-9, "typing 8 PATCHes .../offset-groups/G1 {distance: 8}")
	_check(_calls(fake, "PATCH", "/constraints/G1").is_empty() and s.annotations.is_empty(), "...never a constraint route, and the selection is let go")
	_check(s.undo_label() == "offset distance", "one Undo step: %s" % s.undo_label())
	await s.undo()
	_check(absf(float(fake.offset_groups["G1"]["distance"]) - 5.0) < 1e-9, "Undo PATCHes the old distance (5) back")
	# a leading minus sends the other side; a plain number then keeps the side it is on
	fake.calls.clear()
	await s.edit_dimension("G1", -3.0)
	_check(absf(float(fake.offset_groups["G1"]["distance"]) + 3.0) < 1e-9 and str(_item(s, "G1")["text"]) == "3", "typing -3 flips the side: distance -3, the label still reads 3")
	await s.edit_dimension("G1", 4.0)
	_check(absf(float(fake.offset_groups["G1"]["distance"]) + 4.0) < 1e-9, "typing 4 on the minus side keeps it: distance -4")
	await s.edit_dimension("G1", -2.0)
	_check(absf(float(fake.offset_groups["G1"]["distance"]) - 2.0) < 1e-9, "typing -2 on the minus side sends it back to the plus side: distance 2")
	# zero: refused here, nothing sent
	fake.calls.clear()
	var zero: Dictionary = await s.edit_dimension("G1", 0.0)
	_check(not bool(zero["ok"]) and _calls(fake, "PATCH").is_empty(), "zero is refused with nothing sent")
	# a refusal by the backend is told, and nothing is kept in Undo
	var undo_before: String = s.undo_label()
	fake.fail = "/offset-groups/"
	var refused: Dictionary = await s.edit_dimension("G1", 9.0)
	_check(not bool(refused["ok"]) and str(refused["message"]).begins_with("Couldn't change that offset") and s.undo_label() == undo_before, "a refused PATCH is reported and leaves no Undo step")
	fake.fail = ""
	# a solve that does not converge is kept and said, like any dimension
	fake.converge = false
	var kept: Dictionary = await s.edit_dimension("G1", 6.0)
	_check(bool(kept["ok"]) and str(kept["message"]).contains("conflicts"), "a distance the solver cannot meet is kept and said: %s" % str(kept["message"]))


func _dissolving() -> void:
	var fake := _fake_with_group(5.0)
	var s = await _session(fake)
	# a sketch that cannot be read first is not dissolved (Undo could not bring it back)
	s.toggle_annotation("dimension", "G1")
	fake.calls.clear()
	fake.export_fails = true
	var blocked: Dictionary = await s.delete_annotations()
	fake.export_fails = false
	_check(not bool(blocked["ok"]) and _calls(fake, "DELETE").is_empty() and fake.offset_groups.has("G1") and not s.busy, "Delete on the label with the export unreadable dissolves nothing and says so: %s" % str(blocked["message"]))
	s.annotations.clear()
	s.toggle_annotation("dimension", "G1")
	fake.calls.clear()
	var done: Dictionary = await s.delete_annotations()
	_check(bool(done["ok"]) and fake.offset_groups.is_empty() and s.offset_groups.is_empty() and s.dimension_items().is_empty(), "Delete on the label dissolves the group (the label goes)")
	_check(_calls(fake, "DELETE", "/offset-groups/G1").size() == 1 and _calls(fake, "DELETE", "/constraints/G1").is_empty(), "...by DELETE .../offset-groups/G1, never a constraint DELETE")
	_check(fake.entities.size() == 2 and s.lines.size() == 2, "...and the geometry stays where it is")
	_check(s.undo_label() == "dissolve offset" and _calls(fake, "GET", "/export").size() >= 1, "one Undo step, from the sketch's export taken before")
	await s.undo()
	var put_body: Variant = _calls(fake, "PUT", "/state")[0][1] if not _calls(fake, "PUT", "/state").is_empty() else null
	_check(put_body is String and (put_body as String).contains("offset_groups"), "...the snapshot goes back as the export's own TEXT (a String, never a parsed copy: the float trap), groups in it")
	_check(fake.restores == 1 and fake.offset_groups.has("G1") and s.offset_groups.has("G1") and not _item(s, "G1").is_empty(), "Undo puts the whole sketch back (PUT .../state): the link and its label come back")
	_check(absf(float(fake.offset_groups["G1"]["distance"]) - 5.0) < 1e-9 and int(fake.offset_groups["G1"]["number"]) == 7, "...with its distance and its D number")


func _offset_tool() -> void:
	var fake := _fake_with_group()
	var s = await _session(fake)
	fake.calls.clear()
	var r: Dictionary = await s.offset_entity({"kind": "line", "id": "L1"}, 4.0)
	var posts := _calls(fake, "POST", "/lines/L1/offset")
	_check(bool(r["ok"]) and posts.size() == 1 and posts[0][1].get("linked") == true and absf(float(posts[0][1]["distance"]) - 4.0) < 1e-9, "the Offset tool asks for a linked offset (`linked: true`)")


func _sketch_in_file() -> Dictionary:
	return {"id": "sk-1", "rotation_quarter_turns": 0, "flip": false, "points": {"a": [0, 0], "b": [40, 0], "c": [0, 5.5], "d": [40, 5.5]},
		"entities": [{"id": "L1", "type": "line", "start_point_id": "a", "end_point_id": "b"}, {"id": "L2", "type": "line", "start_point_id": "c", "end_point_id": "d"}],
		"constraints": {}, "offset_groups": [{"id": "G1", "source_entity_ids": ["L1"], "offset_entity_ids": ["L2"], "distance": 5.5, "side": [1], "tangent_point_ids": ["c"]}]}


func _groups_of(payload: Variant) -> Array:
	if payload is Dictionary and (payload as Dictionary).get("sketches") is Array and not ((payload as Dictionary)["sketches"] as Array).is_empty():
		return (((payload as Dictionary)["sketches"] as Array)[0] as Dictionary).get("offset_groups", [])
	return []


func _write_file(path: String, payload: Dictionary) -> String:
	DirAccess.make_dir_recursive_absolute(path.get_base_dir())
	var text := NativeCompose.to_json(payload)
	var f := FileAccess.open(path, FileAccess.WRITE)
	f.store_string(text)
	f.close()
	return text


func _files() -> void:
	var child := {"id": "part-2", "name": "Plate", "features": [], "occurrences": [], "mates": []}
	var occ := {"id": "occ-1", "external_ref": "plate.didsa", "resolved_part_id": null, "name_override": null,
		"transform": {"translation": [10, 0, 0], "rotation_axis": [0, 0, 1], "rotation_angle_degrees": 0}, "suppressed": false, "hidden": false, "fixed": false, "color": null}
	var root := {"id": "part-1", "name": "Asm", "features": [], "occurrences": [occ], "mates": []}
	var text := _write_file(DIR.path_join("plate.didsa"), {"schema_version": 2, "document": {"id": "doc-2", "root_part_id": "part-2", "parts": [child]}, "sketches": [_sketch_in_file()]})
	var root_path := DIR.path_join("asm.didsa")
	_write_file(root_path, {"schema_version": 2, "document": {"id": "doc-1", "root_part_id": "part-1", "parts": [root]}, "sketches": []})
	var want: Array = _groups_of(NativeCompose.parse_exact(text))
	_check(want.size() == 1 and str(want[0]["id"]) == "G1" and absf(float(want[0]["distance"]) - 5.5) < 1e-9, "the fixture file holds the group")
	var composed: Dictionary = NativeCompose.compose(root_path)
	var kept: Array = _groups_of(NativeCompose.parse_exact(str(composed["text"])))
	_check(bool(composed["ok"]) and int(composed["resolved"]) == 1 and kept.size() == 1 and kept[0]["offset_entity_ids"] == ["L2"] and kept[0]["tangent_point_ids"] == ["c"] and absf(float(kept[0]["distance"]) - 5.5) < 1e-9,
		"opening an assembly (NativeCompose.compose folds the referenced file in) keeps the group, every field")
	var alone: Dictionary = NativeCompose.compose(DIR.path_join("plate.didsa"))
	_check(_groups_of(NativeCompose.parse_exact(str(alone["text"]))).size() == 1, "...and a file with no references is passed through whole")
	var minted := CloudRemint.remint_text(text, func(): return "fresh-id")
	var reminted: Array = _groups_of(NativeCompose.parse_exact(minted))
	_check(reminted.size() == 1 and str(reminted[0]["id"]) == "G1" and reminted[0]["source_entity_ids"] == ["L1"] and absf(float(reminted[0]["distance"]) - 5.5) < 1e-9 and minted.contains("fresh-id"), "Save as a copy (the remint) keeps it and renames only the sketch's own id")
	var stamped := ProjectSave.stamp(text, DIR, {})
	_check(stamped != "" and _groups_of(NativeCompose.parse_exact(stamped)).size() == 1, "the project save's stamp keeps it")
	for file in ["plate.didsa", "asm.didsa"]:
		DirAccess.remove_absolute(DIR.path_join(file))
	DirAccess.remove_absolute(DIR)


func _initialize() -> void:
	await _reading()
	await _editing()
	await _dissolving()
	await _offset_tool()
	_files()
	print("SMOKE offset groups: ", "PASSED" if failures == 0 else "%d FAILED" % failures)
	quit(1 if failures > 0 else 0)
