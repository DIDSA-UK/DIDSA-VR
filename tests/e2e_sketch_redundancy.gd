extends SceneTree
## Talks to a real backend, same caveat as the other e2e_*.gd tests (LOCAL ONLY, never against a shared backend). DIDSA-CAD sketch DOF plan, parts 4a-4c: the
## backend refuses a new constraint or dimension that would not lower the degrees of freedom of a sketch that solves (422 `redundant_constraint`). A new part
## and a sketch on XY:
##   * report 1 (4c): a rectangle from the origin and one line-to-line distance; the distance's companion Parallel is refused (both lines are already
##     Horizontal), so no Parallel is kept, the sketch solves with result code 0 and its count is exactly 1;
##   * 4a: Vertical on the (already Vertical) right edge from the menu says "Already implied" and is not taken back as a conflict; after the width, a
##     length on the top edge says "Already defined by other dimensions or relations", cancels that candidate and keeps the selection; nothing is added;
##   * report 2 (4b): a circle on the origin and a line from its west to its east quadrant point with an inferred Horizontal: the Horizontal is refused and
##     dropped silently, the line stays, the sketch solves with result code 0.
## Not used here: Horizontal again on the bottom edge. With the line-to-line distance its "after" count comes back as a lower bound (py-slvs cannot solve
## the probes of that redundant system), so 4a creates it as before (refuse only on an exact answer).
## Run: "$GODOT" --headless --path . --script res://tests/e2e_sketch_redundancy.gd
## Needs secrets.cfg to point at a running backend with part 4a (a throwaway CAD_API_KEY, see docs/status.md "How this has been worked on"). NOT checked:
## how the messages read on a headset.

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const Session := preload("res://scripts/design_table/sketch_session.gd")

var main
var table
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


func point_at(uv: Vector2) -> String:
	for id in s.points:
		if (s.points[id] as Vector2).distance_to(uv) < 0.5 and not s.is_origin(str(id)):
			return str(id)
	return ""


func line_between(a: String, b: String) -> String:
	for id in s.lines:
		var l: Dictionary = s.lines[id]
		if [l["a"], l["b"]].has(a) and [l["a"], l["b"]].has(b):
			return str(id)
	return ""


func of_type(type: String) -> Array:
	return s.constraints.values().filter(func(c): return str(c.get("type", "")) == type)


func solve() -> Dictionary:
	## The backend's own solve answer (result code included), as the flat app's Resolve asks for it.
	var r: Dictionary = await s.api.call(HTTPClient.METHOD_POST, Session.SKETCH + s.sketch_id + "/solve", {})
	return r["json"] if r["ok"] and r["json"] is Dictionary else {}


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

	await main.new_assembly()
	await table.new_part()
	await wait_for(func() -> bool: return table.editor.state == "pick_plane")
	var opened: bool = await table.editor.begin_sketch({"fixed": "XY"})
	s = table.editor.session
	_check(opened and s.origin_id != "", "a sketch opens on XY")
	var said: Array = []
	s.status.connect(func(t): said.append(str(t)))

	# --- report 1: a rectangle drawn from the origin with the line tool, each edge's Horizontal / Vertical inferred, and one line-to-line distance
	s.set_tool("line")
	await s.tap({"uv": Vector2.ZERO, "id": s.origin_id})
	await s.tap({"uv": Vector2(60, 0), "infer": {"kind": "horizontal"}})
	await s.tap({"uv": Vector2(60, 30), "infer": {"kind": "vertical"}})
	await s.tap({"uv": Vector2(0, 30), "infer": {"kind": "horizontal"}})
	var a := point_at(Vector2(0, 0))
	await s.tap({"uv": Vector2.ZERO, "id": a, "infer": {"kind": "vertical"}})
	s.finish_chain()
	var b := point_at(Vector2(60, 0))
	var c := point_at(Vector2(60, 30))
	var d := point_at(Vector2(0, 30))
	var bottom := line_between(a, b)
	var top := line_between(c, d)
	_check(bottom != "" and top != "" and line_between(b, c) != "" and line_between(d, a) != "", "a rectangle from the origin, four lines")
	_check(of_type("horizontal").size() == 2 and of_type("vertical").size() == 2 and s.converged and s.dof == 2, "...with its four inferred relations (dof %d)" % s.dof)
	s.set_tool("dimension")
	s.clear_selection()
	await s.select({"kind": "line", "id": bottom})
	await s.select({"kind": "line", "id": top})
	var made: Dictionary = await s.confirm_ghost("lineDistance", 30.0)
	_check(bool(made["ok"]) and of_type("line_distance").size() == 1, "a line-to-line distance of 30 is taken: %s" % str(made))
	_check(of_type("parallel").is_empty(), "4c: its companion Parallel was refused (both lines are Horizontal), so none is kept: %s" % str(of_type("parallel")))
	_check(not said.any(func(t): return t.begins_with("Already")), "...without a word")
	var answer := await solve()
	_check(bool(answer.get("converged", false)) and int(answer.get("result_code", -1)) == 0 and int(answer.get("dof", -1)) == 1 and not bool(answer.get("dof_is_lower_bound", true)),
		"the sketch solves with result code 0 and an exact count of 1: %s" % str(answer.get("result_code")))

	# --- 4a: a relation the sketch already implies
	var count: int = s.constraints.size()
	s.set_tool("select")
	s.clear_selection()
	await s.select({"kind": "line", "id": line_between(b, c)})
	var refused: Dictionary = await s.apply_menu("vertical")
	_check(not refused["ok"] and refused["message"] == "Already implied", "4a: Vertical on the right edge again says \"Already implied\": %s" % str(refused))
	_check(s.constraints.size() == count and s.selection.size() == 1 and s.converged, "...nothing is added, the selection is kept, the sketch still solves (not a conflict)")

	# --- 4a: a dimension the sketch already implies
	s.set_tool("dimension")
	s.clear_selection()
	await s.select({"kind": "line", "id": bottom})
	var width: Dictionary = await s.confirm_ghost("length", 60.0)
	_check(bool(width["ok"]) and s.dof == 0, "a length of 60 on the bottom edge is taken (dof 0)")
	count = s.constraints.size()
	s.clear_selection()
	await s.select({"kind": "line", "id": top})
	refused = await s.confirm_ghost("length", 60.0)
	_check(not refused["ok"] and refused["message"] == "Already defined by other dimensions or relations", "4a: a length on the top edge says \"Already defined by other dimensions or relations\": %s" % str(refused))
	_check(s.constraints.size() == count and s.ghost("length").is_empty() and s.selection.size() == 1 and s.converged and s.dof == 0, "...nothing added, that candidate cancelled, the selection kept, not a conflict")
	_check(s.undo_label() == "dimension", "...and the undo still holds the width, the last thing made")

	# --- report 2: a circle and a line across it with an inferred Horizontal (beside the rectangle, which stays)
	s.set_tool("circle")
	await s.tap({"uv": Vector2(200, 0)})
	await s.tap({"uv": Vector2(230, 0)})
	var circle_id := str(s.circles.keys()[-1]) if not s.circles.is_empty() else ""
	_check(circle_id != "" and (s.circles[circle_id]["cards"] as Array).size() == 4, "a circle with its four quadrant points")
	var cards: Array = s.circles[circle_id]["cards"] if circle_id != "" else []
	var west := ""
	var east := ""
	for id in cards: # the circle's own quadrant points (the rim point the second tap made is a point of its own, not tied to the centre's height)
		if (s.points[str(id)] as Vector2).distance_to(Vector2(170, 0)) < 0.5:
			west = str(id)
		elif (s.points[str(id)] as Vector2).distance_to(Vector2(230, 0)) < 0.5:
			east = str(id)
	_check(west != "" and east != "", "...its west and east quadrant points")
	var before_h := of_type("horizontal").size()
	said.clear()
	s.set_tool("line")
	await s.tap({"uv": s.points[west], "id": west})
	await s.tap({"uv": s.points[east], "id": east, "infer": {"kind": "horizontal"}})
	s.finish_chain()
	var across := line_between(west, east)
	_check(across != "", "4b: the line from west to east is made")
	_check(of_type("horizontal").size() == before_h, "...its inferred Horizontal was refused (the quadrant points already say it) and is not kept")
	_check(not said.any(func(t): return t.contains("Couldn't keep") or t.begins_with("Already")), "...silently: %s" % str(said))
	answer = await solve()
	_check(bool(answer.get("converged", false)) and int(answer.get("result_code", -1)) == 0, "the sketch solves with result code 0: %s" % str(answer.get("result_code")))

	print("SMOKE ", "PASSED" if failures == 0 else "FAILED %d" % failures)
	quit(1 if failures > 0 else 0)
