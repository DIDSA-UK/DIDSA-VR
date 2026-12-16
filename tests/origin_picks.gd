extends SceneTree
## O5b (DIDSA-CAD docs/origin-scope.md section 10): the Origin's point and axes picked in 3D and from the mates tool, headless, no backend (a request hook answers).
##   * origin_pick.gd: a ray meets the point first, else the axis it passes nearest, else nothing; wire shapes; tree keys; Mate to origin's refusals;
##   * origin_axes.gd: the same hit-test on the drawn Origin (reach, hover, chosen, hidden);
##   * world_origin.gd: the ray against a placed component's own Origin (turned and moved, under an assembly root that carries mm -> m);
##   * mates_tool.gd: point_ref / axis_ref / plane_ref on any occurrence and on the root (`occurrence_id` ""), a mate of one occurrence's Origin to the root's, what a type refuses,
##     the root never driven, a mate's axis_ref lit and listed, Mate to origin's call sequence and its refusals; measure_tool.gd: `origin_item` instead of `subshape_ref`.
## NOT covered: how the laser feels on a thin line, the reach on a headset, a live backend (tests/e2e_origin_mate.gd).
## Run: "$GODOT" --headless --path . --script res://tests/origin_picks.gd  (see tests/README.md)

const OriginPick := preload("res://scripts/origin_pick.gd")
const OriginAxes := preload("res://scripts/design_table/origin_axes.gd")
const WorldOrigin := preload("res://scripts/world_origin.gd")
const MatesTool := preload("res://scripts/mates_tool.gd")
const MeasureTool := preload("res://scripts/measure_tool.gd")


func _part(owner: String, occurrence: String, name: String) -> MeshInstance3D:
	var part := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(40, 40, 40) # mm: the part's own frame
	part.mesh = box
	part.name = name
	part.set_meta("owner_part_id", owner)
	part.set_meta("occurrence_id", occurrence)
	part.set_meta("face_ids", [0, 1])
	part.set_meta("body_ids", ["b", "b"])
	part.set_meta("topology", {"b": {"face_kinds": ["plane", "plane"], "edge_kinds": {}}})
	part.add_to_group("grabbable_parts")
	return part


func _initialize() -> void:
	# --- origin_pick.gd: the maths (millimetres, the part's frame)
	var len := 60.0
	var at_point := OriginPick.hit(Vector3(1, 1, 200), Vector3(0, 0, -1), len, 8.0, 3.0)
	print("SMOKE a ray that passes within reach of the point picks the point, though the three axes meet there: ", at_point.get("item") == "origin")
	var at_x := OriginPick.hit(Vector3(40, 1.5, 200), Vector3(0, 0, -1), len, 8.0, 3.0)
	var at_y := OriginPick.hit(Vector3(1.5, 40, 200), Vector3(0, 0, -1), len, 8.0, 3.0)
	var at_z := OriginPick.hit(Vector3(200, 1.5, 40), Vector3(-1, 0, 0), len, 8.0, 3.0)
	print("SMOKE a ray near the X, the Y and the Z axis picks that axis: ", at_x.get("item") == "x" and at_y.get("item") == "y" and at_z.get("item") == "z", " ", at_x.get("item"), at_y.get("item"), at_z.get("item"))
	print("SMOKE the pick reports how far the ray passed and where the axis was met: ", absf(float(at_x["miss"]) - 1.5) < 0.001 and (at_x["point"] as Vector3).is_equal_approx(Vector3(40, 0, 0)) and absf(float(at_x["along"]) - 200.0) < 0.001)
	print("SMOKE a ray past the reach, past the axis's end, or pointing away picks nothing: ",
		OriginPick.hit(Vector3(40, 5, 200), Vector3(0, 0, -1), len, 8.0, 3.0).is_empty() and OriginPick.hit(Vector3(90, 0.5, 200), Vector3(0, 0, -1), len, 8.0, 3.0).is_empty()
		and OriginPick.hit(Vector3(40, 0.5, -200), Vector3(0, 0, -1), len, 8.0, 3.0).is_empty())
	print("SMOKE two axes in reach: the one the ray passes nearer wins: ", OriginPick.hit(Vector3(2.0, 2.5, 200), Vector3(0, 0, -1), len, 1.0, 5.0).get("item") == "y" and OriginPick.hit(Vector3(2.5, 2.0, 200), Vector3(0, 0, -1), len, 1.0, 5.0).get("item") == "x")
	print("SMOKE the wire references (docs/origin-scope.md section 3): ", OriginPick.wire_ref("origin") == {"point_ref": {"fixed_point": "origin"}} and OriginPick.wire_ref("z") == {"axis_ref": {"fixed_axis": "z"}}
		and OriginPick.wire_ref("YZ") == {"plane_ref": {"fixed_plane": "YZ"}} and OriginPick.wire_ref("W").is_empty() and OriginPick.measure_item("x") == "x" and OriginPick.measure_item("nope") == "")
	print("SMOKE a tree row key names its Origin item and whose it is: ", OriginPick.item_of_key("a/b#axis:y") == "y" and OriginPick.item_of_key("#point:origin") == "origin" and OriginPick.item_of_key("a#plane:xz") == "XZ"
		and OriginPick.item_of_key("a/b") == "" and OriginPick.owner_of_key("a/b#axis:y") == "a/b" and OriginPick.owner_of_key("#plane:xy") == "")
	print("SMOKE Mate to origin is refused, with the reason: the assembly itself, a grounded one (D1), a nested one, a pattern copy, Relax all mates: ",
		OriginPick.mate_to_origin_refusal(false, "", false).contains("assembly itself") and OriginPick.mate_to_origin_refusal(true, "occ-a", false).contains("Float it first")
		and OriginPick.mate_to_origin_refusal(false, "a/b", false).contains("sub-assembly") and OriginPick.mate_to_origin_refusal(false, "a#pattern:1", false).contains("pattern copy")
		and OriginPick.mate_to_origin_refusal(false, "occ-a", true).contains("Relax") and OriginPick.mate_to_origin_refusal(false, "occ-a", false) == "")

	# --- origin_axes.gd: what is drawn is what is hit
	var axes := OriginAxes.new()
	root.add_child(axes)
	axes.setup(100.0, 0.003) # 100 mm axes, 3 mm to the world's centimetre: a reach of 0.02 m is 6.7 mm
	await process_frame
	print("SMOKE the drawn Origin: a ray at the point finds the point, a ray at an axis finds it, a ray at nothing finds nothing: ", axes.pick(Vector3(2, 2, 500), Vector3(0, 0, -1)).get("item") == "origin"
		and axes.pick(Vector3(60, 3, 500), Vector3(0, 0, -1)).get("item") == "x" and axes.pick(Vector3(3, 60, 500), Vector3(0, 0, -1)).get("item") == "y"
		and axes.pick(Vector3(60, 40, 500), Vector3(0, 0, -1)).is_empty())
	axes.set_hover("y")
	axes.set_chosen(["z"])
	print("SMOKE hover and chosen are kept apart and cleared: ", axes.hovered == "y" and axes.chosen == ["z"])
	axes.set_hover("")
	axes.set_chosen([])
	axes.set_rest(false)
	print("SMOKE a hidden Origin is not hit: ", not axes.visible and axes.pick(Vector3(2, 2, 500), Vector3(0, 0, -1)).is_empty())
	axes.set_picking(true)
	print("SMOKE ...unless a feature is picking from it: ", axes.visible and axes.pick(Vector3(2, 2, 500), Vector3(0, 0, -1)).get("item") == "origin")
	axes.set_user_hidden(true)
	print("SMOKE the user's own hide wins over a feature's need: ", not axes.visible)
	axes.queue_free()

	# --- world_origin.gd: a placed component's own Origin, turned and moved, under an assembly root that carries mm -> m
	var assembly_root := Node3D.new()
	assembly_root.scale = Vector3.ONE * 0.001
	root.add_child(assembly_root)
	var a := _part("root", "occ-a", "A")
	var b := _part("root", "occ-b", "B")
	b.transform = Transform3D(Basis(Vector3.UP, PI / 2.0), Vector3(100.0, 0.0, 0.0)) # turned 90 degrees about y, 100 mm along x
	assembly_root.add_child(a)
	assembly_root.add_child(b)
	var mates := MatesTool.new()
	root.add_child(mates)
	var measure := MeasureTool.new()
	root.add_child(measure)
	var world := WorldOrigin.new()
	root.add_child(world)
	world.assembly_root = assembly_root
	world.mates_tool = mates
	world.measure_tool = measure
	await process_frame
	var hold := Node3D.new()
	root.add_child(hold)
	# B's origin is at world (0.1, 0, 0) m; B turned about y by 90 degrees: its local +z is the world +x... (z maps to x), its local +x is the world -z.
	var z_dir := (b.global_transform.basis * Vector3(0, 0, 1)).normalized()
	var ray_from := b.global_transform.origin + z_dir * 0.05 + Vector3(0, 0.002, 0.5) # above B's Z axis 50 mm along it, 2 mm off, aimed down -z of the world
	var got: Dictionary = world.hover(hold, ray_from, Vector3(0, 0, -1), b, -1.0, null)
	print("SMOKE the laser on a turned component's Z axis picks that axis of THAT component: ", got.get("part") == b and got.get("item") == "z", " ", got)
	var off: Dictionary = world.hover(hold, ray_from + Vector3(0, 0.1, 0), Vector3(0, 0, -1), b, -1.0, null)
	print("SMOKE ...(the laser's face in front of the Origin by more than the bias wins instead): ", world.hover(hold, ray_from, Vector3(0, 0, -1), b, 0.3, null).get("item", "") == "", "")
	print("SMOKE ...and a ray well off it picks nothing: ", off.get("item", "") == "")
	var at_b_origin: Dictionary = world.hover(hold, b.global_transform.origin + Vector3(0.002, 0.001, 0.5), Vector3(0, 0, -1), b, -1.0, null)
	print("SMOKE ...the laser at the component's own origin picks its point: ", at_b_origin.get("item") == "origin" and at_b_origin.get("part") == b)
	world.release(hold)

	# --- mates_tool.gd: the references
	var log: Array = []
	mates.request_hook = func(method: int, path: String, body) -> Dictionary:
		log.append({"method": method, "path": path, "body": body})
		if path.ends_with("/mate-to-origin"):
			return {"ok": true, "code": 201, "json": [{"id": "m1"}, {"id": "m2"}, {"id": "m3"}], "error": ""}
		if path.contains("preview-mate-solve"):
			return {"ok": true, "code": 200, "json": {"converged": true}, "error": ""}
		if path.ends_with("/mates") and method == HTTPClient.METHOD_GET:
			return {"ok": true, "code": 200, "json": [], "error": ""}
		return {"ok": true, "code": 200, "json": {}, "error": ""}
	mates.backend_url = "http://example.invalid"
	mates.set_active(true)
	mates._current_owner_part_id = "root"
	print("SMOKE an Origin plane of one occurrence and the assembly's own Origin plane are both picked: ", mates.pick_origin_item("root", "occ-a", "XY", "A", a) and mates.pick_origin_item("root", "", "XY", "Assembly origin"))
	var payload: Dictionary = mates.build_create_payload()
	var refs: Array = payload["references"]
	print("SMOKE ...and sent as plane_ref {fixed_plane} with the occurrence id, the root's as \"\": ", refs == [{"occurrence_id": "occ-a", "plane_ref": {"fixed_plane": "XY"}}, {"occurrence_id": "", "plane_ref": {"fixed_plane": "XY"}}], " ", refs)
	mates.clear_picks()
	print("SMOKE a point picked on one occurrence and on the root: point_ref {fixed_point} on each: ", mates.pick_origin_item("root", "occ-a", "origin", "A", a) and mates.pick_origin_item("root", "occ-b", "origin", "B", b)
		and (mates.build_create_payload()["references"] as Array).all(func(r): return r.get("point_ref") == {"fixed_point": "origin"}))
	mates.clear_picks()
	mates.try_pick_origin(null, "z")
	mates.pick_origin_item("root", "occ-b", "z", "B", b)
	var axis_refs: Array = mates.build_create_payload()["references"]
	print("SMOKE an axis picked on the assembly (try_pick_origin, no part) and on a component: axis_ref {fixed_axis}: ", axis_refs == [{"occurrence_id": "", "axis_ref": {"fixed_axis": "z"}}, {"occurrence_id": "occ-b", "axis_ref": {"fixed_axis": "z"}}], " ", axis_refs)
	print("SMOKE the same occurrence twice is still refused (an Origin is no way round it): ", not mates.pick_origin_item("root", "occ-b", "x", "B", b))
	mates.clear_picks()
	mates.pick_origin_item("root", "occ-a", "x", "A", a)
	mates.try_pick_origin(null, "x")
	var drawn: Array = mates.picked_origins()
	print("SMOKE ...picked_origins says which: ", drawn.size() == 2 and drawn[0]["item"] == "x" and drawn[0]["part"] == a and drawn[1]["part"] == null and drawn[1]["occurrence_id"] == "")
	print("SMOKE ...an Origin pick is no face entity (the measure and the sketch-line paths skip it): ", mates.picked_entities().is_empty())
	mates.clear_picks()
	# a mate of an occurrence's origin to the root's, the call the backend sees: three coincident planes in turn (one pair per mate, each its own POST)
	log.clear()
	mates.pick_origin_item("root", "occ-a", "XZ", "A", a)
	mates.pick_origin_item("root", "", "XZ", "Assembly origin")
	var previews: Array = log.filter(func(e): return str(e["path"]).contains("preview-mate-solve"))
	print("SMOKE the second Origin pick asks the backend for a preview with the root's reference in it: ", not previews.is_empty() and (previews[-1]["body"]["references"] as Array)[1] == {"occurrence_id": "", "plane_ref": {"fixed_plane": "XZ"}}, " ", previews.size())
	mates.clear_picks()

	# --- what a type refuses
	mates.mate_type = "gear"
	print("SMOKE a gear mate takes no Origin (it turns on real faces): ", not mates.pick_origin_item("root", "occ-a", "x", "A", a) and mates.status_text().contains("gear"), " ", mates.status_text())
	mates.mate_type = "coincident"
	print("SMOKE the rule is a pure function too: ", MatesTool.origin_rejection("x", "gear", false) != "" and MatesTool.origin_rejection("x", "coincident", true) != "" and MatesTool.origin_rejection("XY", "coincident", true) == "" and MatesTool.origin_rejection("x", "concentric", false) == "")

	# --- the root is never the part a mate moves
	mates.clear_picks()
	mates.pick_origin_item("root", "", "x", "Assembly origin")
	mates.pick_origin_item("root", "occ-a", "x", "A", a)
	print("SMOKE of an occurrence and the root, the occurrence is the one that moves, whichever order they were picked in (never the root): ", mates._choose_driven("", "occ-a") == "occ-a" and mates._choose_driven("occ-a", "") == "occ-a")
	mates.clear_picks()
	mates.mate_type = "width"
	mates._picks = [{"owner_part_id": "root", "occurrence_id": "occ-a"}, {"owner_part_id": "root", "occurrence_id": "occ-a"}, {"owner_part_id": "root", "occurrence_id": ""}, {"owner_part_id": "root", "occurrence_id": ""}]
	print("SMOKE a Width mate whose part-to-centre picks are the assembly's Origin planes moves a real occurrence, never the root (\"\"): ", mates._driven_for_picks() == "occ-a", " ", mates._driven_for_picks())
	mates._picks = [] # (stand-in picks: nothing to un-highlight, nothing for the type setter's preview to read)
	mates.mate_type = "coincident"

	# --- a mate's axis_ref is lit / listed, not silently dropped
	var lit: Dictionary = MatesTool.highlight_for({"id": "mt", "type": "concentric", "references": [
		{"occurrence_id": "occ-a", "axis_ref": {"fixed_axis": "z"}}, {"occurrence_id": "", "axis_ref": {"fixed_axis": "z"}}]}, [a, b])
	var origins: Array = lit.get("origins", [])
	print("SMOKE a stored mate's axis_ref {fixed_axis} is lit as an Origin axis on both sides and not listed as skipped: ", origins.size() == 2 and origins.any(func(o): return str(o.get("item")) == "z" and str(o.get("occurrence_id")) == "occ-a") and (lit.get("skipped", []) as Array).is_empty(), " ", lit)
	var odd: Dictionary = MatesTool.highlight_for({"id": "mt2", "type": "concentric", "references": [
		{"occurrence_id": "occ-a", "axis_ref": {"sketch_line_ref": {"sketch_id": "s", "entity_id": "l"}}}, {"occurrence_id": "occ-b", "axis_ref": {"edge_ref": {"body_id": "b", "index": 0, "shape_type": "edge"}}}]}, [a, b])
	print("SMOKE a mate's axis along a sketch line is listed as skipped, saying so; an edge is lit as an edge: ", (odd.get("entries", []) as Array).size() == 1 and (odd.get("skipped", []) as Array).any(func(s): return str(s).contains("sketch line")), " ", odd.get("skipped"))

	# --- Mate to origin: the call sequence, and the refusals before anything is sent
	log.clear()
	var done: Dictionary = await mates.mate_to_origin("root", "occ-a", "A")
	var posts: Array = log.filter(func(e): return e["method"] == HTTPClient.METHOD_POST)
	print("SMOKE Mate to origin posts to .../occurrences/occ-a/mate-to-origin and reports the three mates it made: ", done["ok"] and posts.size() == 1 and str(posts[0]["path"]) == "/parts/root/occurrences/occ-a/mate-to-origin" and (done["mates"] as Array).size() == 3, " ", done, " ", log.map(func(e): return e["path"]))
	print("SMOKE ...after writing the component's own pose, so the solve starts where it is, and re-reads the mates: ", log.size() >= 3 and str(log[0]["path"]) == "/parts/root/occurrences/occ-a" and log[0]["method"] == HTTPClient.METHOD_PATCH and log.any(func(e): return str(e["path"]) == "/parts/root/mates"))
	log.clear()
	var refused_root: Dictionary = await mates.mate_to_origin("root", "", "the assembly")
	print("SMOKE the assembly itself is refused before anything is sent: ", not refused_root["ok"] and log.is_empty() and str(refused_root["error"]).contains("assembly"))
	log.clear()
	print("SMOKE (a grounded component is refused too: D1, covered by the pure refusal above and by the tree's bar): ", OriginPick.mate_to_origin_refusal(true, "occ-a", false) != "")

	# --- O7: a MANUAL mate of a grounded component to the assembly's own Origin is refused up front (the backend stores it and never solves it; "mate the other part to it" does not exist for the root)
	mates.clear_picks()
	mates.occurrences = {"occ-a": {"fixed": true}, "occ-b": {"fixed": false}}
	log.clear()
	mates.pick_origin_item("root", "occ-a", "XY", "A", a)
	mates.pick_origin_item("root", "", "XY", "Assembly origin")
	var grounded_pure := MatesTool.grounded_to_own_origin(mates._picks, mates.occurrences)
	await process_frame # (the second pick's preview asked the backend: not what is counted)
	log.clear()
	var grounded_try: Dictionary = await mates.create_mate()
	print("SMOKE a grounded component's Origin plane picked with the assembly's: refused before anything is sent, in Mate to origin's words (%s)" % str(grounded_try.get("error")),
		grounded_pure == "occ-a" and not grounded_try["ok"] and log.is_empty() and str(grounded_try["error"]).contains("grounded: Float it first") and str(grounded_try["error"]).begins_with("Can't mate") and mates.status_text() == grounded_try["error"] and mates._picks.size() == 2)
	mates.clear_picks()
	mates.pick_origin_item("root", "", "z", "Assembly origin")
	mates.pick_origin_item("root", "occ-a", "z", "A", a)
	await process_frame
	log.clear()
	print("SMOKE ...whichever pick is first: ", MatesTool.grounded_to_own_origin(mates._picks, mates.occurrences) == "occ-a" and not (await mates.create_mate())["ok"] and log.is_empty())
	mates.clear_picks()
	mates.pick_origin_item("root", "occ-b", "XY", "B", b)
	mates.pick_origin_item("root", "", "XY", "Assembly origin")
	print("SMOKE a FREE component to the assembly's Origin is not refused: ", MatesTool.grounded_to_own_origin(mates._picks, mates.occurrences) == "")
	mates.clear_picks()
	mates.pick_origin_item("root", "occ-a", "origin", "A", a)
	mates.pick_origin_item("root", "occ-b", "origin", "B", b)
	print("SMOKE ...nor a grounded component to ANOTHER component's Origin (the other part can move): ", MatesTool.grounded_to_own_origin(mates._picks, mates.occurrences) == "")
	mates.clear_picks()
	mates.pick_origin_item("root", "occ-a", "XY", "A", a)
	mates.pick_origin_item("root", "", "XY", "Assembly origin")
	await process_frame
	mates.relaxed = true # (Relax all mates: nothing is solved, the mate is stored as it always was)
	log.clear()
	var relaxed_try: Dictionary = await mates.create_mate()
	mates.relaxed = false
	print("SMOKE ...with Relax all mates on it is not refused (nothing is solved there; the mate is stored): ", relaxed_try["ok"] and log.any(func(e): return e["method"] == HTTPClient.METHOD_POST and str(e["path"]).ends_with("/mates")), " ", relaxed_try)
	mates.clear_picks()
	mates.occurrences = {}
	log.clear()
	mates.request_hook = func(method: int, path: String, _body) -> Dictionary:
		log.append(path)
		if path.ends_with("/mate-to-origin"):
			return {"ok": false, "code": 422, "json": {"detail": {"type": "already_mated_to_origin"}}, "error": "422"}
		return {"ok": true, "code": 200, "json": {}, "error": ""}
	var twice: Dictionary = await mates.mate_to_origin("root", "occ-b", "B")
	print("SMOKE a second Mate to origin (the backend's 422 already_mated_to_origin) says so in words: ", not twice["ok"] and not str(twice["error"]).contains("{"), " ", twice["error"])

	# --- measure_tool.gd: origin_item in place of subshape_ref
	var m_origin := MeasureTool.entity_ref({"occurrence_id": "", "origin_item": "XY"})
	var m_face := MeasureTool.entity_ref({"occurrence_id": "occ-a", "subshape_ref": {"body_id": "b", "index": 2}})
	print("SMOKE Measure sends origin_item for an Origin pick, subshape_ref for a face: ", m_origin == {"occurrence_id": "", "origin_item": "XY"} and m_face == {"occurrence_id": "occ-a", "subshape_ref": {"body_id": "b", "index": 2}}, " ", m_origin)

	quit()
