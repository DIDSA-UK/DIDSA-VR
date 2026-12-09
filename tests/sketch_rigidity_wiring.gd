extends SceneTree
## DIDSA-CAD sketch DOF plan, part 3 (this replaces F7's count of constraints): the backend's freedom answer (`solve.free_point_ids`, `dof`, `dof_is_lower_bound`) wired into the
## sketch from its own wire shapes, no backend. Session: `note_freedom` / `is_point_free` / `is_point_pinned`, `rigidity()` (a point is fully constrained when the last solve converged and
## it is not free; an unlisted point is free), `entity_states()` (green only when no defining point is free, whatever the constraints say; a line both horizontal and vertical, two lines
## both parallel and perpendicular and a constraint the solve failed are over), `is_fully_constrained` (the padlock: converged, exact 0). A response without the set (an older backend) or with
## `null` (an opted-out solve) keeps the last answer. The pre-grab rule (`PointDrag.refusal_for`) reads the same set; the mobility oracle is only an extra refusal. The view: the state
## reaches the drawn entity in the flat app's order (over, construction, fully, plain), a changed state redraws an entity whose geometry did not change, and a drag frame (`redraw_moved`)
## keeps the colours. VR makes no backend solve mid-drag (the projector runs locally; only the drop sends solve-and-refresh), and the drop never opts out of the analysis.
## NOT checked: a render (the colours are read from the mesh's vertex colours), the feel, a headset, a real backend (tests/e2e_sketch_rigidity.gd does that).
## Run: "$GODOT" --headless --path . --script res://tests/sketch_rigidity_wiring.gd  (see tests/README.md)

const Session := preload("res://scripts/design_table/sketch_session.gd")
const PointDrag := preload("res://scripts/design_table/point_drag.gd")
const View := preload("res://scripts/design_table/sketch_view.gd")

var failures := 0


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func _con(id: String, type: String, fields: Dictionary) -> Dictionary:
	var c := {"id": id, "type": type}
	c.merge(fields)
	return c


func _hv(id: String, type: String, line: String, a: String, b: String) -> Dictionary:
	return _con(id, type, {"line_id": line, "point_a_id": a, "point_b_id": b})


func _dist(id: String, a: String, b: String, d: float) -> Dictionary:
	return _con(id, "distance", {"point_a_id": a, "point_b_id": b, "distance": d, "orientation": "linear"})


func _rect_constraints(width: bool, height: bool) -> Array:
	## A rectangle A B C D hung on the origin O: A is held by a Horizontal and a distance to O (two freedoms), then the rectangle's own four Horizontal / Vertical and its dimensions.
	var out: Array = [
		_con("oa-h", "horizontal", {"point_a_id": "O", "point_b_id": "A"}), _dist("oa-d", "O", "A", 10.0),
		_hv("h1", "horizontal", "ab", "A", "B"), _hv("v1", "vertical", "bc", "B", "C"), _hv("h2", "horizontal", "cd", "D", "C"), _hv("v2", "vertical", "da", "A", "D")]
	if width:
		out.append(_dist("w", "A", "B", 40.0))
	if height:
		out.append(_dist("hh", "B", "C", 20.0))
	return out


const FREE_LINE := ["f", "g"] ## what the backend names free when the rectangle is fully dimensioned on the origin: only the separate free line
const HALF := ["C", "D", "f", "g"] ## ...with the width but not the height: the two corners the height would hold, and the free line


func _sketch(constraints: Array, dof: int, converged := true, failed: Array = [], locked: Array = [], free: Variant = null, lower_bound := false) -> Object:
	## The rectangle, a separate free line F (f -> g) and the origin, as the backend's state and entities would arrive. `free`: the solve's `free_point_ids` (an Array), or null = the
	## answer carries none (an older backend).
	var xy := {"O": [0.0, 0.0], "A": [10.0, 0.0], "B": [50.0, 0.0], "C": [50.0, 20.0], "D": [10.0, 20.0], "f": [30.0, 40.0], "g": [45.0, 55.0]}
	var pts: Array = []
	for id in xy:
		pts.append({"id": id, "x": xy[id][0], "y": xy[id][1], "is_locked": locked.has(id)})
	var s = Session.new(Callable())
	s.sketch_id = "SK"
	s.origin_id = "O"
	var solve := {"dof": dof, "converged": converged, "solver_reported_failed_constraint_ids": failed, "dof_is_lower_bound": lower_bound}
	if free is Array:
		solve["free_point_ids"] = free
	s._ingest_state({"points": pts, "constraints": constraints, "solve": solve})
	s._ingest_entities({"entities": [
		{"type": "line", "id": "ab", "start_point_id": "A", "end_point_id": "B"}, {"type": "line", "id": "bc", "start_point_id": "B", "end_point_id": "C"},
		{"type": "line", "id": "cd", "start_point_id": "C", "end_point_id": "D"}, {"type": "line", "id": "da", "start_point_id": "D", "end_point_id": "A"},
		{"type": "line", "id": "F", "start_point_id": "f", "end_point_id": "g"}]})
	return s


func _states(s, kind := "line") -> Dictionary:
	var all: Dictionary = s.entity_states()
	var out := {}
	for k in all:
		if str(k).begins_with(kind + ":"):
			out[str(k).substr(kind.length() + 1)] = all[k]
	return out


func _rect_is(st: Dictionary, want: String) -> bool:
	for id in ["ab", "bc", "cd", "da"]:
		if st.get(id) != want:
			return false
	return true


func _mobility(projector, s, id: String) -> int:
	var pts := {}
	for pid in s.points:
		pts[pid] = [s.points[pid].x, s.points[pid].y]
	return projector.mobility(pts, s.constraints.values(), s.lines, id, PointDrag.pinned_ids(s))


func _count_colour(view, want: Color) -> int:
	var cols: PackedColorArray = view._geo.mesh.surface_get_arrays(0)[Mesh.ARRAY_COLOR]
	var n := 0
	for c in cols:
		if absf(c.r - want.r) < 0.01 and absf(c.g - want.g) < 0.01 and absf(c.b - want.b) < 0.01 and c.a > 0.95:
			n += 1
	return n


func _initialize() -> void:
	# --- the rules: an unlisted point is free, a listed one the solve did not name free is pinned, nothing is green when the solve did not converge
	var s = _sketch(_rect_constraints(true, true), 4, true, [], [], FREE_LINE)
	var r: RefCounted = s.rigidity()
	_check(r.is_pinned("A") and r.is_pinned("C") and r.is_pinned("O") and r.is_free("f") and r.is_free("g"), "rigidity(): the rectangle's corners and the origin are pinned (listed, not named free), the free line's ends are free")
	_check(s.is_point_pinned("C") and s.is_point_free("f") and s.is_point_free("never-heard-of") and not s.is_point_pinned("never-heard-of"), "...a point the solve did not list is free, whatever else is known (a point just drawn, a response in flight)")
	_check(r.is_fully("C") and not r.is_fully("f") and not r.is_fully("never-heard-of"), "...fully = pinned and the solve converged")
	var not_converged = _sketch(_rect_constraints(true, true), 0, false, [], [], FREE_LINE)
	_check((not_converged.rigidity() as RefCounted).is_pinned("C") and not (not_converged.rigidity() as RefCounted).is_fully("C"), "...a solve that did not converge makes nothing fully constrained (the point is still pinned for a drag's gate)")
	_check(r.entity_state([]) == "free" and r.entity_state(["A", "B"]) == "fully" and r.entity_state(["A", "f"]) == "free" and r.entity_state(["A", "never-heard-of"]) == "free", "entity_state: no points is free; fully only when none of them is free; an unlisted one is free")

	# --- the backend decides, a count of constraints does not
	s = _sketch(_rect_constraints(true, true), 2, true, [], [], ["B", "D", "f", "g"])
	var st := _states(s)
	_check(st["da"] == "free" and st["ab"] == "free" and st["bc"] == "free" and st["cd"] == "free" and st["F"] == "free", "a rectangle every dimension of which was made (a count would say 0 left) but the backend names two corners free (a redundant constraint cancelled a real freedom): every line has a free end, none is green: %s" % str(st))
	s = _sketch(_rect_constraints(true, false), 1, true, [], [], ["B", "C", "f", "g"])
	st = _states(s)
	_check(st["da"] == "fully" and st["ab"] == "free" and st["bc"] == "free" and st["cd"] == "free" and st["F"] == "free", "a rectangle drawn from the origin with one distance, the backend naming only the two right-hand corners free: only the left edge is fully constrained: %s" % str(st))
	s = _sketch(_rect_constraints(true, false), 5, true, [], [], HALF)
	st = _states(s)
	_check(st["ab"] == "fully" and st["bc"] == "free" and st["cd"] == "free" and st["da"] == "free" and st["F"] == "free", "with the width but not the height: only the line held at both ends (ab) is fully constrained: %s" % str(st))
	s = _sketch(_rect_constraints(true, true), 2, true, [], [], FREE_LINE)
	st = _states(s)
	_check(_rect_is(st, "fully") and st["F"] == "free", "with its height too the rectangle is fully constrained; the separate free line still is not: %s" % str(st))
	_check(not s.entity_states().has("point:A") and s.entity_states().has("line:ab"), "entity_states names lines, circles, arcs ... as `kind:id` and no points")
	s = _sketch(_rect_constraints(true, true), 0, true, [], [], [])
	st = _states(s)
	_check(_rect_is(st, "fully") and st["F"] == "fully", "an exact 0 with nothing named free: every entity is fully constrained, the free line too (nothing is counted, nothing is grounded by a client rule)")
	_check(s.is_fully_constrained() and s.constraint_state() == "full", "...and the padlock says so")
	s = _sketch(_rect_constraints(true, true), 0, true, [], [], [], true)
	_check(not s.is_fully_constrained() and s.constraint_state() == "under" and _rect_is(_states(s), "fully"), "a lower-bound 0 is never the padlock (the colours follow the set, which then names every point that might move)")
	s = _sketch(_rect_constraints(true, true), 3, true, [], [], FREE_LINE)
	_check(not s.is_fully_constrained(), "a count above 0 is not the padlock, nor is one below")
	var empty = Session.new(Callable())
	_check(empty.entity_states().is_empty() and empty.rigidity() != null and not empty.is_fully_constrained(), "an empty sketch has no states and no padlock")

	# --- no answer yet: nothing is green on doubt
	s = _sketch(_rect_constraints(true, true), 0, true)
	st = _states(s)
	_check(_rect_is(st, "free") and st["F"] == "free", "a backend that sends no set (older): every point is free, no line is green: %s" % str(st))
	_check(not s.is_fully_constrained() and s.constraint_state() == "under", "...and its dof 0 is not the padlock (such a backend counts a floating rigid shape as 0 too): never green on doubt")
	var pts_now: Array = []
	for id in s.points:
		pts_now.append({"id": id, "x": s.points[id].x, "y": s.points[id].y, "is_locked": false})
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 2, "converged": true, "free_point_ids": FREE_LINE, "solver_reported_failed_constraint_ids": []}})
	_check(_rect_is(_states(s), "fully"), "...and the first answer that carries one is taken at once")
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 2, "converged": true, "solver_reported_failed_constraint_ids": []}})
	_check(_rect_is(_states(s), "fully") and s.is_point_pinned("C"), "a response without the field leaves the last answer unchanged (an older backend)")
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 0, "converged": true, "solver_reported_failed_constraint_ids": []}})
	_check(not s.is_fully_constrained(), "...but its dof is not trusted for the padlock: the solve that gave it carried no set (an earlier solve's set does not vouch for it)")
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 2, "converged": true, "free_point_ids": null, "solver_reported_failed_constraint_ids": []}})
	_check(_rect_is(_states(s), "fully") and s.is_point_pinned("C"), "...and so does `null` (a solve that opted out of the analysis: the last colours stay)")
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 3, "converged": true, "free_point_ids": ["C", "f", "g"], "solver_reported_failed_constraint_ids": []}})
	_check(_states(s)["bc"] == "free" and _states(s)["cd"] == "free" and _states(s)["ab"] == "fully" and _states(s)["da"] == "fully", "...a new set replaces the old one, it is not merged into it (C is free now, so bc and cd are no longer green)")
	s.lines["extra"] = {"a": "f", "b": "g"}
	s.points["new"] = Vector2(70, 70)
	s.lines["drawn"] = {"a": "A", "b": "new"}
	_check(_states(s)["drawn"] == "free" and _states(s).has("extra"), "a point drawn since the last solve is free, so its line is not green (and an entity added without a solve is read)")

	# --- a line that is both horizontal and vertical is red, however the solve answered
	var both = _rect_constraints(false, false)
	both.append(_hv("x1", "vertical", "ab", "A", "B"))
	s = _sketch(both, 1, true, [], [], FREE_LINE)
	st = _states(s)
	_check(st["ab"] == "over" and st["F"] == "free", "a line that is both horizontal and vertical is over (the solve converged, so nothing else would say so): %s" % str(st))
	_check(st["bc"] == "over" and st["da"] == "over", "...and so are the lines that share its endpoints (a point is forced over: the entity holding it is red)")
	_check(s.on_contradictory_line("A") and s.on_contradictory_line("B") and not s.on_contradictory_line("C") and not s.on_contradictory_line("f"), "on_contradictory_line reads contradictory_points: the line's two endpoints")
	var by_ends: Array = [_con("hp", "horizontal", {"point_a_id": "f", "point_b_id": "g"}), _con("vp", "vertical", {"point_a_id": "g", "point_b_id": "f"})]
	s = _sketch(by_ends, 2)
	_check(_states(s)["F"] == "over", "...also when the Horizontal and the Vertical name only the line's two points, not the line")
	only_h_check()
	var pp: Array = [_con("pa", "parallel", {"line1_id": "ab", "line2_id": "F"}), _con("pe", "perpendicular", {"line1_id": "F", "line2_id": "ab"})]
	s = _sketch(pp, 2)
	st = _states(s)
	_check(st["ab"] == "over" and st["F"] == "over" and st["cd"] == "free", "two lines that are both parallel and perpendicular are both over: %s" % str(st))
	s = _sketch([_con("pa", "parallel", {"line1_id": "ab", "line2_id": "F"})], 4)
	_check(_states(s)["ab"] == "free" and s.contradictory_points().is_empty(), "...a parallel alone is not")

	# --- a constraint the last solve failed: its points' entities are over; nothing else is green
	s = _sketch(_rect_constraints(true, true), 0, false, ["w"], [], FREE_LINE)
	st = _states(s)
	_check(st["ab"] == "over" and st["da"] == "over" and st["F"] == "free" and st["cd"] != "fully", "the points of a constraint the solve reported failed are forced over: their lines are over, the others are not green: %s" % str(st))
	s = _sketch(_rect_constraints(true, true), 0, false, [], [], FREE_LINE)
	_check(not ("fully" in _states(s).values()), "a solve that did not converge colours nothing green, even where the set names no point free")

	# --- the pre-grab rule reads the set
	var d := PointDrag.new()
	d.synchronous = true
	s = _sketch(_rect_constraints(false, false), 4, true, [], [], FREE_LINE) # the set pins the rectangle (the constraints themselves would let it move): only the set can say so
	_check(not d.begin(s, "C", Vector2(50, 20)) and d.refusal.contains("fully constrained"), "a corner the backend does not name free (dof 4, so not the whole sketch) is refused as fully constrained: %s" % d.refusal)
	_check(not d.begin(s, "A", Vector2(10, 0)) and d.refusal != "", "...so is A, the corner the origin holds")
	d = PointDrag.new()
	d.synchronous = true
	_check(d.begin(s, "f", Vector2(30, 40)) and d.refusal == "", "...the free line's end still starts a drag")
	d.cancel()
	s = _sketch(_rect_constraints(true, false), 5, true, [], [], HALF)
	d = PointDrag.new()
	d.synchronous = true
	_check(d.begin(s, "C", Vector2(50, 20)), "a corner of the half-dimensioned rectangle, named free, starts a drag")
	d.cancel()
	_check(not d.begin(s, "B", Vector2(50, 0)) and d.refusal.contains("fully constrained"), "...and B, which the width holds (not named free), does not: %s" % d.refusal)
	s = _sketch(_rect_constraints(true, true), 0, false, ["w"], [], FREE_LINE)
	d = PointDrag.new()
	d.synchronous = true
	_check(s.failed_point_ids().has("B") and not d.begin(s, "B", Vector2(50, 0)) and d.refusal.contains("over-constrained"), "a point of a constraint the solve failed is refused as over-constrained: %s" % d.refusal)
	var redundant = _rect_constraints(true, true)
	redundant.append(_dist("w2", "D", "C", 40.0))
	s = _sketch(redundant, 0, true, [], [], FREE_LINE)
	d = PointDrag.new()
	d.synchronous = true
	_check(not s.on_contradictory_line("B") and not d.begin(s, "B", Vector2(50, 0)) and d.refusal.contains("fully constrained"), "a redundant but consistent set is not over: the set pins the point, so it is refused as fully constrained, not as over: %s" % d.refusal)
	s = _sketch(_rect_constraints(true, true), 2, true, [], [], [])
	d = PointDrag.new()
	d.synchronous = true
	_check(not d.begin(s, "C", Vector2(50, 20)) and d.refusal.contains("fully constrained"), "a set that names nothing free refuses a corner (the whole-sketch case is the same rule, not a second one): %s" % d.refusal)
	s = _sketch([_dist("fg", "f", "g", 20.0)], 3, true, [], [], FREE_LINE)
	d = PointDrag.new()
	d.synchronous = true
	_check(d.begin(s, "f", Vector2(30, 40)), "a floating shape's points drag (the backend names them free: translation and rotation are left)")
	d.cancel()
	s = _sketch(_rect_constraints(true, true), 4)
	d = PointDrag.new()
	d.synchronous = true
	_check(not d.begin(s, "C", Vector2(50, 20)) and d.refusal.contains("fully constrained"), "with no set at all (an older backend) the mobility oracle is still an extra refusal: the rigid rectangle's corner does not move: %s" % d.refusal)

	# --- the mobility oracle (spec 13.6): 0 / 1 / 2 directions at first order; -1 when it has no answer
	var Projector := load("res://scripts/motion/sketch_projector.gd")
	s = _sketch(_rect_constraints(true, true), 4)
	_check(_mobility(Projector, s, "C") == 0 and _mobility(Projector, s, "A") == 0 and _mobility(Projector, s, "f") == 2, "mobility: a corner of the rigid rectangle 0, the corner the origin holds 0, a point no constraint reaches 2")
	s = _sketch(_rect_constraints(true, false), 5)
	_check(_mobility(Projector, s, "C") == 1 and _mobility(Projector, s, "D") == 1 and _mobility(Projector, s, "B") == 0, "...without the height C and D can slide along the sides (1), B is held by the width (0)")
	s = _sketch([_dist("of", "O", "f", 50.0)], 1)
	_check(_mobility(Projector, s, "f") == 1, "...a point at a distance from a pinned one moves on its circle (1, at first order)")
	s = _sketch([_con("hp", "horizontal", {"point_a_id": "f", "point_b_id": "g"})], 3)
	_check(_mobility(Projector, s, "f") == 2 and _mobility(Projector, s, "g") == 2, "...a free line kept horizontal: each end still goes anywhere (the pair translates), 2")
	var tangent = _rect_constraints(true, false)
	tangent.append(_con("st", "spline_tangent", {"segment_a_p0": "A", "segment_a_p1": "B", "segment_a_p2": "C", "segment_a_p3": "D", "segment_b_p0": "D", "segment_b_p1": "D", "segment_b_p2": "f", "segment_b_p3": "g"}))
	s = _sketch(tangent, 0, true, [], [], HALF)
	_check(_mobility(Projector, s, "C") == -1, "...a spline tangency in the group: no answer (-1)")
	d = PointDrag.new()
	d.synchronous = true
	_check(d.begin(s, "C", Vector2(50, 20)), "...and the oracle then has no say: the backend's set (C free) decides, the drag starts")
	d.cancel()
	s = _sketch(tangent, 0, true, [], [], ["f", "g"])
	d = PointDrag.new()
	d.synchronous = true
	_check(not d.begin(s, "C", Vector2(50, 20)) and d.refusal.contains("fully constrained"), "...and with C not named free it is refused: %s" % d.refusal)

	# --- entity_states is kept between redraws and recomputed when a solve or an edit changes what it reads
	s = _sketch(_rect_constraints(true, false), 5, true, [], [], HALF)
	var first: Dictionary = s.entity_states()
	_check(s.entity_states() == first and is_same(s.entity_states(), first), "entity_states: a second pass with nothing changed is the kept answer (a hover redraw does not recompute)")
	s.note_freedom(["f", "g"], s.points.keys())
	_check(_states(s)["bc"] == "fully" and first["line:bc"] == "free", "...but a new freedom answer taken without a new solve's state is read afresh, not answered from the kept result")
	s.note_freedom(HALF, s.points.keys())
	pts_now = []
	for id in s.points:
		pts_now.append({"id": id, "x": s.points[id].x, "y": s.points[id].y, "is_locked": false})
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 2, "converged": true, "free_point_ids": FREE_LINE, "solver_reported_failed_constraint_ids": []}})
	_check(_rect_is(_states(s), "fully"), "...and a new solve's answer (the height added) is read afresh: the rectangle turns fully constrained")
	s._ingest_state({"points": pts_now, "constraints": _rect_constraints(true, true), "solve": {"dof": 4, "converged": false, "free_point_ids": FREE_LINE, "solver_reported_failed_constraint_ids": ["w"]}})
	_check(_states(s)["ab"] == "over", "...also a failed list")
	s.lines["extra"] = {"a": "f", "b": "g"}
	_check(_states(s).has("extra"), "...and a line added without a solve")

	# --- VR makes no backend solve while a drag runs; the drop is one solve-and-refresh that carries the analysis (it must refresh the colours)
	var calls: Array = []
	s = _sketch(_rect_constraints(true, false), 5, true, [], [], HALF)
	var held = s # (a lambda takes the variables as they are when it is made)
	var api := func(method: int, path: String, body: Variant) -> Dictionary:
		calls.append([method, path, body])
		var pts: Array = []
		for id in held.points:
			pts.append({"id": id, "x": held.points[id].x, "y": held.points[id].y, "is_locked": false})
		return {"ok": true, "json": {"points": pts, "constraints": held.constraints.values(), "solve": {"dof": 3, "converged": true, "free_point_ids": ["f", "g", "C"], "solver_reported_failed_constraint_ids": []}, "profile": {"status": "no_loop"}}}
	s.api = api
	var colours_before := _states(s).duplicate()
	d = PointDrag.new()
	d.synchronous = true
	d.begin(s, "f", Vector2(30, 40))
	for i in 5:
		d.step(Vector2(30 + i, 40 + i))
	_check(calls.is_empty() and _states(s) == colours_before, "a drag in progress asks the backend nothing and the colours stay as the last solve left them")
	var drop := d.finish()
	var moved: Dictionary = await s.drop_points(drop)
	var body: Variant = calls[0][2] if calls.size() > 0 else null
	_check(bool(moved["ok"]) and calls.size() == 1 and str(calls[0][1]).ends_with("/solve-and-refresh") and body is Dictionary and not (body as Dictionary).has("freedom"), "the drop is one solve-and-refresh that does not opt out of the freedom analysis (so the colours refresh)")
	_check(s.is_point_free("C") and not s.is_point_free("B") and _states(s)["da"] == "fully" and s.dof == 3, "...and its answer is the new set: %s" % str(_states(s)))

	# --- the view
	var view = View.new()
	root.add_child(view)
	view.setup({"origin": Vector3.ZERO, "x": Vector3.RIGHT, "y": Vector3.UP, "n": Vector3.BACK}, Vector2(0.4, 0.3), Vector2(50, 30), 0.004, load("res://ui/didsa_ui_theme.tres"))
	await process_frame
	_check(View._object_colour(false, "free", false, View.OBJECT_COLOUR) == View.OBJECT_COLOUR and View._object_colour(false, "fully", false, View.OBJECT_COLOUR) == View.FULL_COLOUR, "_object_colour: plain stays the base, fully is green")
	_check(View._object_colour(false, "over", false, View.OBJECT_COLOUR) == View.FAILED_COLOUR and View._object_colour(true, "free", false, View.OBJECT_COLOUR) == View.FAILED_COLOUR, "...over, or on the solver's failed list, is red")
	_check(View._object_colour(false, "fully", true, View.OBJECT_COLOUR) == View.CONSTRUCTION_COLOUR and View._object_colour(false, "over", true, View.OBJECT_COLOUR) == View.FAILED_COLOUR, "...construction geometry stays construction-coloured when fully constrained, and shows red when over (the flat app's order: over, construction, fully, plain)")

	s = _sketch(_rect_constraints(true, false), 5, true, [], [], HALF)
	view.rebuild(s, [], {})
	var green_half := _count_colour(view, View.FULL_COLOUR)
	var plain_half := _count_colour(view, View.OBJECT_COLOUR)
	s = _sketch(_rect_constraints(true, true), 2, true, [], [], FREE_LINE) # the same drawing, a different state: the cached pieces must not be reused
	view.rebuild(s, [], {})
	var green_full := _count_colour(view, View.FULL_COLOUR)
	var plain_full := _count_colour(view, View.OBJECT_COLOUR)
	print("SMOKE BENCH info: vertices green / plain, half-dimensioned ", green_half, " / ", plain_half, ", fully dimensioned ", green_full, " / ", plain_full)
	_check(green_half > 0 and green_half < green_full and plain_half > 0, "half-dimensioned: only the one line the backend pins at both ends is green, the rest are plain")
	_check(green_full > green_half and plain_full > 0 and plain_full < plain_half, "fully dimensioned rectangle: its four lines are green, the separate free line stays plain (a state change redraws an entity whose points did not move)")
	var cons = _rect_constraints(true, true)
	cons.append(_hv("x1", "vertical", "ab", "A", "B"))
	s = _sketch(cons, 4, true, [], [], FREE_LINE)
	view.rebuild(s, [], {})
	_check(_count_colour(view, View.FAILED_COLOUR) > 0, "a line both horizontal and vertical is drawn red")

	# a drag frame keeps the colours
	s = _sketch(_rect_constraints(true, true), 2, true, [], [], FREE_LINE)
	view.rebuild(s, [], {})
	var before := [_count_colour(view, View.FULL_COLOUR), _count_colour(view, View.OBJECT_COLOUR), _count_colour(view, View.FAILED_COLOUR)]
	s.points["g"] = Vector2(48.0, 58.0) # the free line's end moves (a drag frame's accepted point)
	view.redraw_moved(s, ["g"])
	var after := [_count_colour(view, View.FULL_COLOUR), _count_colour(view, View.OBJECT_COLOUR), _count_colour(view, View.FAILED_COLOUR)]
	_check(before[0] > 0 and after == before, "a drag frame (redraw_moved) keeps every colour: green rectangle, plain free line: %s -> %s" % [str(before), str(after)])
	s.points["C"] = Vector2(52.0, 20.0)
	s.points["B"] = Vector2(50.0, 1.0)
	view.redraw_moved(s, ["B", "C"])
	_check(_count_colour(view, View.FULL_COLOUR) == before[0], "...also when the moved points are a fully constrained entity's own")

	print("SMOKE ", "PASSED" if failures == 0 else "FAILED %d" % failures)
	quit(1 if failures > 0 else 0)


func only_h_check() -> void:
	var s = _sketch([_con("hp", "horizontal", {"point_a_id": "f", "point_b_id": "g"})], 3)
	_check(_states(s)["F"] == "free" and s.contradictory_points().is_empty(), "...a Horizontal alone is not")
