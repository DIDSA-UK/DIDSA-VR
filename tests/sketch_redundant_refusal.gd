extends SceneTree
## DIDSA-CAD docs/bug-report-2026-12-03-sketch-dof-plan.md, parts 4a-4c, as logic against the fake backend. The backend refuses a new constraint or dimension
## that repeats what the sketch already says (422 `redundant_constraint`, kind "dimension" or "relation"); the session:
##   * 4a: says "Already defined by other dimensions or relations" for a dimension and "Already implied" for a relation; a refusal is not a conflict (nothing
##     is deleted, no undo step is taken back); a refused dimension cancels its candidate (no ghost: the Dimension tool's drop goes back to picking) and keeps
##     the selection; a menu choice that makes several constraints (Fix, Equal on three lines) skips one refused and keeps the others, and says "Already
##     implied" only when every one is refused; Unfix's undo makes each Fix again with its number (not checked);
##   * 4b: an inferred relation the backend refuses is dropped silently (no message), the line stays;
##   * 4c: a line-to-line distance brings a Parallel with it (as the flat app), in the same undo step, unless the Parallel is refused: then it is not made; a
##     Parallel the solve cannot take goes back out and the distance is kept.
## NOT checked here: the real backend's decision (tests/e2e_sketch_redundancy.gd), the look on a headset.
## Run: "$GODOT" --headless --path . --script res://tests/sketch_redundant_refusal.gd  (see tests/README.md)

const Session := preload("res://scripts/design_table/sketch_session.gd")
const Flow := preload("res://scripts/design_table/dimension_preview.gd")
const Fake := preload("res://tests/helpers/fake_cad.gd")

var failures := 0


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func _session(fake) -> Object:
	var s = Session.new(Callable(fake, "handle"))
	s.owner_part_id = "P"
	await s.open_sketch({"fixed": "XY"})
	return s


func _draw_line(s, a: Vector2, b: Vector2) -> String:
	s.set_tool("line")
	await s.tap({"uv": a})
	await s.tap({"uv": b})
	s.finish_chain()
	return str(s.lines.keys()[-1])


func _of_type(fake, type: String) -> Array:
	return fake.cons.values().filter(func(c): return str(c.get("type", "distance")) == type)


func _count(fake, prefix: String) -> int:
	return fake.calls.filter(func(c): return str(c[0]).begins_with(prefix)).size()


func _refuse(type: String, kind: String) -> Callable:
	return func(body) -> String: return kind if str((body as Dictionary).get("type", "distance")) == type else ""


func _inferred_relation() -> void:
	var fake := Fake.new()
	fake.redundant = _refuse("horizontal", "relation")
	var s = await _session(fake)
	var said: Array = []
	s.status.connect(func(t): said.append(t))
	s.set_tool("line")
	await s.tap({"uv": Vector2(0, 0)})
	var r: Dictionary = await s.tap({"uv": Vector2(40, 1), "infer": {"kind": "horizontal"}})
	_check(bool(r.get("ok", true)) and s.lines.size() == 1, "4b: the line is made though its inferred Horizontal is refused")
	_check(_of_type(fake, "horizontal").is_empty() and _count(fake, "POST /sketch/sketches/sk1/constraints") == 1, "...the Horizontal was asked for and not made")
	_check(said.filter(func(t): return str(t).contains("Couldn't keep") or str(t).contains("Already")).is_empty(), "...and nothing is said (no message for inference)")
	_check(s.undo_label() == "line" and await s.undo() and s.lines.is_empty(), "...one Undo takes the line out")


func _two_lines_picked(fake) -> Object:
	var s = await _session(fake)
	var l1 := await _draw_line(s, Vector2(0, 0), Vector2(40, 0))
	var l2 := await _draw_line(s, Vector2(0, 20), Vector2(40, 20))
	s.set_tool("dimension")
	await s.select({"kind": "line", "id": l1})
	await s.select({"kind": "line", "id": l2})
	return s


func _companion_parallel() -> void:
	var fake := Fake.new()
	var s = await _two_lines_picked(fake)
	var made: Dictionary = await s.confirm_ghost("lineDistance", 20.0)
	_check(made["ok"] and _of_type(fake, "line_distance").size() == 1 and _of_type(fake, "parallel").size() == 1, "4c: a line-to-line distance brings a Parallel with it when it is not refused")
	_check(s.undo_label() == "dimension" and await s.undo() and fake.cons.is_empty(), "...one Undo takes both out")

	fake = Fake.new()
	fake.redundant = _refuse("parallel", "relation")
	s = await _two_lines_picked(fake)
	var said: Array = []
	s.status.connect(func(t): said.append(t))
	made = await s.confirm_ghost("lineDistance", 20.0)
	_check(made["ok"] and _of_type(fake, "line_distance").size() == 1 and _of_type(fake, "parallel").is_empty(), "4c: a refused Parallel is not made; the distance is")
	_check(said.filter(func(t): return str(t).contains("Already")).is_empty(), "...and nothing is said about it")
	_check(await s.undo() and fake.cons.is_empty(), "...one Undo takes the distance out")

	fake = Fake.new()
	s = await _two_lines_picked(fake)
	# The solve cannot take the Parallel (the fake does not converge while one is in): it goes back out, the distance stays.
	var real_handle := Callable(fake, "handle")
	s.api = func(method: int, path: String, body = null) -> Dictionary:
		fake.converge = _of_type(fake, "parallel").is_empty()
		return real_handle.call(method, path, body)
	made = await s.confirm_ghost("lineDistance", 20.0)
	fake.converge = true
	_check(made["ok"] and _of_type(fake, "line_distance").size() == 1 and _of_type(fake, "parallel").is_empty(), "4c: a Parallel the solve cannot take goes back out and the distance is kept")
	_check(s.undo_label() == "dimension" and await s.undo() and fake.cons.is_empty(), "...and the Undo step holds only the distance")

	fake = Fake.new()
	fake.converge = false # a conflict kept earlier: the sketch does not solve, before or after, and the solve names neither new one
	s = await _two_lines_picked(fake)
	await s.refresh(false)
	made = await s.confirm_ghost("lineDistance", 20.0)
	_check(made["ok"] and _of_type(fake, "line_distance").size() == 1 and _of_type(fake, "parallel").size() == 1,
		"4c: in a sketch already not solving, the Parallel stays unless the solve names it (the take-back rule)")

	fake = Fake.new()
	s = await _two_lines_picked(fake)
	said = []
	s.status.connect(func(t): said.append(t))
	var handle := Callable(fake, "handle")
	s.api = func(method: int, path: String, body = null) -> Dictionary:
		if method == HTTPClient.METHOD_POST and body is Dictionary and str((body as Dictionary).get("type", "")) == "parallel":
			return {"ok": false, "code": 500, "json": null, "error": "server error"}
		return handle.call(method, path, body)
	made = await s.confirm_ghost("lineDistance", 20.0)
	_check(made["ok"] and _of_type(fake, "line_distance").size() == 1 and said.any(func(t): return str(t).begins_with("Couldn't keep the lines parallel")),
		"4c: a Parallel that fails for another reason is said, the distance kept")
	_check(str(made["message"]).begins_with("Couldn't keep the lines parallel"), "...and returned with the kept dimension, so the editor shows it instead of \"Dimension set.\"")


func _refused_dimension() -> void:
	var fake := Fake.new()
	fake.redundant = _refuse("distance", "dimension")
	var s = await _session(fake)
	var l1 := await _draw_line(s, Vector2(0, 0), Vector2(40, 0))
	s.set_tool("dimension")
	await s.select({"kind": "line", "id": l1})
	var flow := Flow.new()
	flow.sync(s)
	var g: Dictionary = s.ghost("length")
	_check(not g.is_empty(), "a line's length is offered")
	flow.stage = "pad"
	flow.frozen = g
	var undo_before: int = s._undo.size()
	fake.calls.clear()
	var said: Array = []
	s.status.connect(func(t): said.append(t))
	var r: Dictionary = await s.confirm_ghost("length", 40.0, g)
	_check(not r["ok"] and r["message"] == "Already defined by other dimensions or relations", "4a: a refused dimension says so in the flat app's words")
	_check(said.has("Already defined by other dimensions or relations") and not said.any(func(t): return str(t).contains("conflicts")), "...on the status line, not as a conflict")
	_check(_count(fake, "DELETE") == 0 and s._undo.size() == undo_before and fake.cons.is_empty(), "...nothing is deleted, no undo step is added or taken, nothing made")
	_check(s.ghost("length").is_empty() and not s.ghosts.is_empty() and s.selection.size() == 1, "...that candidate is cancelled, the selection kept with its other candidates")
	flow.sync(s)
	if flow.stage == "pad":
		flow.step_back(s) # what table_editor.dimension_typed does after a refused drop
	_check(flow.stage == "preview" and flow.chosen == "", "...so the Dimension tool's drop steps back to the other candidates")


func _refused_relation() -> void:
	var fake := Fake.new()
	fake.redundant = _refuse("horizontal", "relation")
	var s = await _session(fake)
	var l1 := await _draw_line(s, Vector2(0, 0), Vector2(40, 3))
	s.set_tool("select")
	await s.select({"kind": "line", "id": l1})
	fake.calls.clear()
	var r: Dictionary = await s.apply_menu("horizontal")
	_check(not r["ok"] and r["message"] == "Already implied", "4a: a refused relation from the menu says \"Already implied\"")
	_check(_count(fake, "DELETE") == 0 and s.undo_label() == "line" and s.selection.size() == 1, "...it is not taken back as a conflict, and the selection is kept")

	r = await s._apply_constraint("horizontal", [{"kind": "line", "id": l1}]) # the Horizontal tool's path
	_check(not r["ok"] and r["message"] == "Already implied" and _count(fake, "DELETE") == 0, "...and the same from the Horizontal tool")


func _two_lines_selected(fake) -> Object:
	var s = await _session(fake)
	var l1 := await _draw_line(s, Vector2(0, 0), Vector2(40, 0))
	var l2 := await _draw_line(s, Vector2(0, 20), Vector2(40, 20))
	s.set_tool("select")
	await s.select({"kind": "line", "id": l1})
	await s.select({"kind": "line", "id": l2})
	return s


func _skips_implied() -> void:
	var fake := Fake.new()
	var made := [0]
	fake.redundant = func(body) -> String:
		if str(body.get("type", "")) != "fixed":
			return ""
		made[0] += 1
		return "relation" if made[0] == 2 else ""
	var s = await _two_lines_selected(fake)
	var said: Array = []
	s.status.connect(func(t): said.append(str(t)))
	var r: Dictionary = await s.apply_menu("fix")
	_check(r["ok"] and _of_type(fake, "fixed").size() == 1, "a menu choice making several constraints skips one refused as already implied and keeps the others")
	_check(not said.any(func(t): return t.begins_with("Already")), "...without a word")
	_check(s.undo_label() == "fix" and await s.undo() and _of_type(fake, "fixed").is_empty(), "...one Undo takes the kept one out")


func _all_refused() -> void:
	var fake := Fake.new()
	fake.redundant = _refuse("fixed", "relation")
	var s = await _two_lines_selected(fake)
	var r: Dictionary = await s.apply_menu("fix")
	_check(not r["ok"] and r["message"] == "Already implied" and _of_type(fake, "fixed").is_empty() and s.selection.size() == 2,
		"when every one is refused: nothing made, \"Already implied\", the selection kept")


func _unfix_undo_numbered() -> void:
	## Undo of Unfix makes each Fix again with the old number, so the backend does not check them (part 4a) and none is refused because another
	## re-made Fix already determines its points.
	var fake := Fake.new()
	var s = await _session(fake)
	var l1 := await _draw_line(s, Vector2(0, 0), Vector2(40, 0))
	var l2 := await _draw_line(s, Vector2(0, 20), Vector2(40, 20))
	var a := str(s.lines[l1]["a"])
	var b := str(s.lines[l2]["a"])
	fake.cons["kf"] = {"id": "kf", "type": "fixed", "point_ids": [a, b]} # two points of different lines: one Fix made again per point
	await s.refresh(false)
	s.numbers["kf"] = 7
	s.set_tool("select")
	s.clear_selection()
	await s.select({"kind": "point", "id": a})
	var r: Dictionary = await s.unfix_selection()
	var bodies: Array = (s._undo.back()["calls"] as Array).map(func(c): return c[2] if c.size() > 2 else {})
	_check(r["ok"] and bodies.size() == 2 and bodies.all(func(body): return int((body as Dictionary).get("number", -1)) == 7), "Unfix's undo makes each Fix again with the old number: %s" % str(bodies))
	fake.redundant = _refuse("fixed", "relation") # what an unnumbered re-make could get
	await s.undo()
	_check(_of_type(fake, "fixed").size() == 2, "...so neither is refused")


func _initialize() -> void:
	await _inferred_relation()
	await _companion_parallel()
	await _refused_dimension()
	await _refused_relation()
	await _skips_implied()
	await _all_refused()
	await _unfix_undo_numbered()
	print("SMOKE redundant refusal failures: ", failures)
	quit(1 if failures > 0 else 0)
