extends SceneTree
## Talks to a real backend, same caveat as the other e2e_*.gd tests (LOCAL ONLY, never against a shared backend): the colours and the drag gates come from the backend's own freedom
## answer (DIDSA-CAD sketch DOF plan, part 3: `solve.free_point_ids`, `dof`, `dof_is_lower_bound`), not from a count of constraints. A new part and a sketch on XY, then the first report
## of the plan: a rectangle drawn from the origin and ONE line-to-line distance (the height, whose companion Parallel is redundant: a count says 0 left, the truth is 1).
##   * before any dimension: nothing is green and the answer names the three corners the origin does not hold (and the rectangle's centre) free;
##   * after the distance: the backend's count is exactly 1 and names the two right-hand corners free (the left ones are pinned), so ONLY THE LEFT EDGE is "fully", the padlock is off;
##   * the drag gate follows the set: the top-left corner is refused, a right-hand corner starts a drag, and a drop (one solve-and-refresh that does not opt out) keeps the colours;
##   * after the width too: every edge is fully constrained, the count is an exact 0 and the padlock is on.
## Run: "$GODOT" --headless --path . --script res://tests/e2e_sketch_rigidity.gd
## Needs secrets.cfg to point at a running backend (a throwaway CAD_API_KEY, see docs/status.md "How this has been worked on"). NOT checked: how the colours read on a headset.

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const PointDrag := preload("res://scripts/design_table/point_drag.gd")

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


func corner_at(uv: Vector2) -> String:
	for id in s.points:
		if (s.points[id] as Vector2).distance_to(uv) < 0.5 and not s.is_origin(str(id)): # (the rectangle's corner on the origin is a point of its own, held by a Coincident)
			return str(id)
	return ""


func line_between(a: String, b: String) -> String:
	for id in s.lines:
		var l: Dictionary = s.lines[id]
		if [l["a"], l["b"]].has(a) and [l["a"], l["b"]].has(b):
			return str(id)
	return ""


func states_of(lines: Dictionary) -> Dictionary:
	var out := {}
	for name in lines:
		out[name] = str(s.entity_states().get("line:%s" % lines[name], "?"))
	return out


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
	_check(opened and s.origin_id != "", "a sketch opens on XY and the backend names its origin point")

	# --- a rectangle from the origin, no dimension yet
	s.set_tool("rectangle")
	await s.tap({"uv": Vector2.ZERO, "id": s.origin_id})
	await s.tap({"uv": Vector2(60, 30)})
	var o: String = s.origin_id
	var a := corner_at(Vector2(0, 0))
	var b := corner_at(Vector2(60, 0))
	var c := corner_at(Vector2(60, 30))
	var d := corner_at(Vector2(0, 30))
	_check(a != "" and b != "" and c != "" and d != "", "a rectangle with a corner on the origin and three more corners")
	var lines := {"bottom": line_between(a, b), "right": line_between(b, c), "top": line_between(c, d), "left": line_between(d, a)}
	_check(not lines.values().has(""), "its four edges are lines of the sketch")
	_check(not s.free_point_ids.is_empty() and s.dof == 2 and not s.dof_is_lower_bound, "the backend's answer carries the set and an exact count: dof %d (the width and the height), %d free points" % [s.dof, s.free_point_ids.size()])
	_check(s.is_point_pinned(o) and s.is_point_pinned(a) and s.is_point_free(b) and s.is_point_free(c) and s.is_point_free(d), "...the origin and the corner tied to it are pinned and the other three corners are free")
	var st := states_of(lines)
	_check(not st.values().has("fully") and not st.values().has("over"), "with no dimension nothing is green or red: %s" % str(st))

	# --- one line-to-line distance: the height
	s.set_tool("dimension")
	s.clear_selection()
	await s.select({"kind": "line", "id": lines["bottom"]})
	await s.select({"kind": "line", "id": lines["top"]})
	var made: Dictionary = await s.confirm_ghost("lineDistance", 30.0)
	_check(bool(made["ok"]), "a line-to-line distance of 30 between the bottom and the top is taken: %s" % str(made))
	_check(s.converged and s.dof == 1 and not s.dof_is_lower_bound, "the backend's count is exactly 1 (the width): dof %d, lower bound %s" % [s.dof, str(s.dof_is_lower_bound)])
	_check(s.is_point_pinned(d) and s.is_point_pinned(a) and s.is_point_free(b) and s.is_point_free(c), "...and names the two right-hand corners free (and the left ones pinned): %s" % str(s.free_point_ids.keys()))
	st = states_of(lines)
	_check(st["left"] == "fully" and st["bottom"] == "free" and st["right"] == "free" and st["top"] == "free", "ONLY THE LEFT EDGE is fully constrained: %s" % str(st))
	_check(s.constraint_state() == "under" and not s.is_fully_constrained() and s.constraint_summary() == "1 DOF left.", "...so the padlock is off and the status says 1 DOF left: %s" % s.constraint_summary())

	# --- the drag gate follows the set, and a drop keeps the colours fresh
	s.set_tool("select")
	await s.load_shape_structure(c)
	var gate := PointDrag.new()
	gate.synchronous = true
	var dragged: bool = gate.begin(s, c, s.points[c])
	_check(dragged, "a right-hand corner (named free) starts a drag: %s" % gate.refusal)
	if dragged:
		var from: Vector2 = s.points[c]
		for i in range(1, 11):
			gate.step(from + Vector2(float(i), 0.0))
		var drop: Dictionary = gate.finish()
		var result: Dictionary = await s.drop_points(drop)
		_check(bool(result["ok"]) and s.converged, "the drop is one solve-and-refresh and the backend takes it: %s" % str(result["message"]))
		_check(s.dof == 1 and s.is_point_pinned(d) and s.is_point_free(c) and s.is_point_free(b), "...and its answer is a fresh set (the drop does not opt out of the analysis): dof %d, free %s" % [s.dof, str(s.free_point_ids.keys())])
		st = states_of(lines)
		_check(st["left"] == "fully" and st["right"] == "free", "...the colours after the drop are the same: %s" % str(st))
	var held := PointDrag.new()
	held.synchronous = true
	var started: bool = held.begin(s, d, s.points[d])
	_check(not started and not held.live and held.refusal.contains("constrained"), "a press on the top-left corner (listed, not named free) is refused: %s" % held.refusal)
	held.cancel()

	# --- the width too: everything is fully constrained
	s.set_tool("dimension")
	s.clear_selection()
	await s.select({"kind": "line", "id": lines["bottom"]})
	var width: Dictionary = await s.confirm_ghost("length", 60.0)
	_check(bool(width["ok"]), "a length of 60 on the bottom edge is taken: %s" % str(width))
	_check(s.converged and s.dof == 0 and not s.dof_is_lower_bound and s.free_point_ids.is_empty(), "the backend's count is an exact 0 and names no point free: dof %d, free %s" % [s.dof, str(s.free_point_ids.keys())])
	st = states_of(lines)
	_check(not st.values().has("free") and not st.values().has("over"), "every edge is fully constrained: %s" % str(st))
	_check(s.constraint_state() == "full" and s.is_fully_constrained() and s.constraint_summary() == "Fully constrained.", "...and the padlock is on: %s" % s.constraint_summary())

	print("SMOKE ", "PASSED" if failures == 0 else "FAILED %d" % failures)
	quit(1 if failures > 0 else 0)
