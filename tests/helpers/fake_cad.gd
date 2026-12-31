extends RefCounted
## A small FAKE of the DIDSA-CAD backend's part-editing routes, shared by the design table's tests: it speaks the real routes'
## shapes (sketch points / lines / rectangles / circles / arcs / polygons / constraints / solve-and-refresh / export, planes,
## sketch features, extrude / fillet / chamfer, occurrences) closely enough that the exact call sequences can be pinned
## without a server. It also looks like cad_api.gd (is_configured / request / fetch_bytes), so it can stand in for the
## table's api object. The real thing is tests/e2e_design_table.gd.
##
## Knobs: `fail` (a path fragment whose POSTs fail with a 422), `converge`, `occurrences` (owner id -> rows for GET
## .../occurrences), `sketches_3d` / `trouble_3d` (3D sketches, fake_sketch3d.gd), `plane_for` (Callable(body) -> the plane a create-plane call answers with), `mesh_bytes`.

const FakeFrames := preload("res://tests/helpers/fake_frames.gd")
const FakeSketch3D := preload("res://tests/helpers/fake_sketch3d.gd")
const CadApi := preload("res://scripts/design_table/cad_api.gd")

var calls: Array = [] ## ["POST /path", body]
var backend_url := "fake://one" ## which server this is (the text fonts are asked once for each)
var text_fonts := [{"name": "Open Sans", "group": "simple", "bold": true, "italic": true}, {"name": "Roboto", "group": "simple", "bold": true, "italic": true}, {"name": "Rajdhani", "group": "technical", "bold": true, "italic": false}, {"name": "Bungee", "group": "decorative", "bold": false, "italic": false}] ## GET /sketch/text-fonts
var no_glyph := "日" ## a text with this character (or a font change on one) is refused as the real backend refuses what no bundled font has
var points := {}
var entities: Array = [] ## export-shaped dicts
var cons := {}
var offset_groups := {} ## id -> the linked offset groups (W1): what solve-and-refresh and export carry as `offset_groups`, PATCH / DELETE .../offset-groups/{id} change, and the state snapshot keeps (the fake moves no geometry: a test places the offset itself)
var last_solve_body: Variant = null ## the body of the last solve-and-refresh (a drop's point_updates / anchor_point_ids)
var n := 0
var fail := "" ## a path fragment whose POST should fail with a 422
var converge := true
var dof_answer := 2 ## the `dof` every solve-and-refresh answers with
var dof_is_lower_bound := false ## `dof_is_lower_bound` the solves answer with
var free_ids: Variant = null ## the `free_point_ids` the solves answer with (an Array of point ids), or null = the simple default: every point free except the origin and the locked ones (as the real backend, which never lists a pinned point)
var send_freedom := true ## false: the solves leave `free_point_ids` out altogether (an older backend)
var failed_ids: Array = [] ## `solver_reported_failed_constraint_ids` the solves answer with (only meaningful with converge off, as the real backend)
var occurrences := {}
var plane_for: Callable = Callable()
var mesh_bytes := PackedByteArray()
var mesh_of := {} ## part id -> its own glb, in place of `mesh_bytes`
var mesh_ok := true
var configured := true
var created_parts: Array = [] ## {id, name} for each POST /document/parts
var feature_warnings: Array = [] ## the non-blocking notes a feature POST / PATCH answers with (the real backend: a loft guide bent to meet a section)
var track_rows := false ## opt-in: a POST of a feature adds its row to feature_rows (the request body merged in) and a DELETE of it takes the row away, like the real backend
var sketches_3d := {} ## feature id -> fake_sketch3d.gd: what POST .../sketch-3d-features made, or a test put there
var trouble_3d := Callable() ## (call: "create", "get", "edit" or "state") -> null for the usual, or {"answer": an answer in place of the server's, "done": whether it did it all the same}
var frames := FakeFrames.new() ## the fabrications of the part (fake_frames.gd)
var slow_frames := 0 ## how many frames each answer takes (a load that is left half-way)
var slow_mesh_frames := 0 ## the same for the answer to a mesh fetch, which is the mesh there is when it comes
var api_features: Array = [] ## what /health lists (Extrude / Sweep offer only what is here)
var profile_answer := {} ## the GET .../profile answer ({} = no closed shape, one open chain only if `profile_open_chain`)


func load_api_features() -> void:
	pass


func has_api_feature(feature: String) -> bool:
	return api_features.has(feature)


var profile_open_chain := false ## the sketch's profile answers `open_chain: true` while there is no closed shape (a thin Revolve's open profile)
var cascade_preview := true ## false: a server that can not say what a delete takes with it
var also_go: Array = [] ## what else it says would go (a reference that only it knows)
var feature_rows := {} ## part id -> the rows GET .../features answers with (and PATCH / cascade DELETE change)
var origin := false ## whether GET .../sketches/{id} (which creates the sketch's origin point, as the real backend does, lazily) is routed
var origin_id := ""
var ref_points := {} ## "body:vertex index" -> the pinned point POST .../convert-entities/vertex made for it (idempotent, like the real route)
var vertex_positions := {} ## "body:vertex index" -> where that vertex lands in the sketch (default (index, 0))
var edge_circles := {} ## "body:edge index" -> {c: Vector2, r: float, full: bool}: the circular edges (coplanar with the sketch) POST .../convert-entities/edge turns into a circle / arc
var circle_made := {} ## "body:edge index" -> the circle / arc id that route made (idempotent per edge, like the real route since the references overhaul: a second call answers with the one already made)
var edge_ellipses := {} ## "body:edge index" -> {c: Vector2, a: float, b: float}: the full elliptical edges POST .../convert-entities/edge turns into a pinned ellipse (idempotent per edge)
var ellipse_made := {}
var reference_rows = null ## what GET .../external-references answers with (an Array), or null for "no such route"
var reattached: Array = [] ## [point id, body, vertex / edge index] of each POST .../reattach
var confirmed: Array = [] ## point ids of each POST .../confirm
var pinned := {} ## point ids the backend reports as is_locked
var sketch_flip := false ## GET .../sketches/{id} says the sketch is flipped (the flat app flipped it): an older backend then sends no frame, so the table refuses it
var sketch_plane: Variant = null ## what GET .../sketches/{id} says the plane is ("XY" for a reference plane, null for one made on a face)
var reference_ids := {} ## id -> true: what a convert route asked to be a reference helper made (points and shapes), as the real backend's Sketch.reference_ids
var edge_vertices_for: Callable = Callable() ## Callable(body id, edge index) -> [vertex index a, vertex index b]: the two corners of a STRAIGHT edge, for POST .../convert-entities/edge on one
var face_lines := {} ## "body:face index" -> [vertex index a, vertex index b]: a flat face seen edge-on, for POST .../convert-entities/face
var face_axes := {} ## "body:face index" -> Vector2: where a round face's axis is, for POST .../convert-entities/face
var reference_dimensions := {} ## id -> {id, kind, refs: [{type, id}]}: the reference (driven) dimensions POST .../reference-dimensions made (value computed on read, like the real backend)
var face_made := {} ## "body:face index" -> the answer that route gave (idempotent per face, like the real one)
var coarse_bodies: Array = [] ## what POST .../coarse-preview answers with: [{body_id, source, mesh: {vertices, normals, triangle_indices, ...}}]
var merge_refusal: Variant = null ## a Dictionary: POST .../points/merge answers 400 with {"detail": that} (the backend's structured refusal)
var export_fails := false ## GET .../export answers 500
var restores := 0 ## how many PUT .../state the fake has taken
var split_trim_fails := false ## POST .../split-trim answers 422 (the client then falls back to trim)
var trim_fails := false ## POST .../trim (and a circle / arc trim) answers 422
var view_filters := true ## whether the (fake) backend's OpenAPI lists the glb's hidden / rollback parameters
var saved_hidden := {} ## part id -> the feature ids its Hide / Show has hidden (PATCH .../visibility)
var filtered_mesh_bytes := PackedByteArray() ## what a glb fetch WITH hidden_feature_ids / rollback_excluded_feature_ids answers
var redundant: Callable = Callable() ## Callable(create body) -> "dimension" / "relation" / "": a constraint POST (one with no `number`) the backend refuses as already implied, 422 `redundant_constraint` (DIDSA-CAD plan part 4a)
var axes: Array = [] ## docs/origin-scope.md 5.2 (O2): the world axes ("x" / "y" / "z") the sketch gets a locked construction Line for, as the real backend makes one for every axis parallel to the plane: from the origin Point to a pinned tip `AXIS_LENGTH` along it. Needs `origin`. The Lines and tips are in `entities` / `points` like the real backend's
var axis_dirs := {"x": Vector2(1, 0), "y": Vector2(0, 1), "z": Vector2(0, 1)} ## each axis' direction in the sheet
var origin_at := Vector2.ZERO ## where the part origin projects onto the sheet: the origin Point's place when `axes` (or a test) say so
var axis_lines := {} ## axis -> the Line's id, as the real `world_axis_lines`
var axis_tips := {} ## axis -> the tip Point's id
var locked_attempts: Array = [] ## each PATCH / PUT / DELETE the client sent at an axis Line or a tip: the real backend answers 422 `origin_geometry_locked`; the fake does the same and keeps a note, so a test can say "nothing was sent"
const AXIS_LENGTH := 10.0
var auto_origin: Variant = null ## an Array [x, y, z]: where POST .../features/sketch with "origin": "auto" says the sketch's origin landed (the flat app's face default); null = the backend's answer is "no origin" (resolved_origin null)


func is_configured() -> bool:
	return configured


func request(method: int, path: String, body = null) -> Dictionary:
	for i in slow_frames:
		await Engine.get_main_loop().process_frame
	if frames.is_mine(path):
		calls.append(["%s %s" % [{HTTPClient.METHOD_GET: "GET", HTTPClient.METHOD_POST: "POST", HTTPClient.METHOD_PUT: "PUT", HTTPClient.METHOD_DELETE: "DELETE"}[method], path], body])
		return await frames.handle(method, path, null if body == null else JSON.parse_string(JSON.stringify(body)))
	var answer := handle(method, path, body)
	if path.ends_with("/features") and method == HTTPClient.METHOD_GET and not frames.frames.is_empty():
		answer["json"] = answer["json"] + frames.frames.keys().map(frames.feature)
	return answer


func supports_view_filters() -> bool:
	calls.append(["GET /openapi.json", null])
	return view_filters


func fetch_bytes(path: String) -> Dictionary:
	calls.append(["GET " + path, null])
	for i in slow_mesh_frames:
		await Engine.get_main_loop().process_frame
	var filtered := path.contains("hidden_feature_ids") or path.contains("rollback_excluded_feature_ids")
	return {"ok": mesh_ok, "code": 200, "json": null, "bytes": filtered_mesh_bytes if filtered else mesh_of.get(path.get_slice("/", 3), mesh_bytes), "error": ""}


func next_id(prefix: String) -> String:
	n += 1
	return "%s%d" % [prefix, n]


func make_axes() -> void:
	## The origin Point at `origin_at` and, for each of `axes`, the locked construction Line and its pinned tip (idempotent). What the real refresh does for every Part sketch.
	if origin_id == "":
		origin_id = next_id("pt")
	points[origin_id] = origin_at
	pinned[origin_id] = true
	for axis in axes:
		if axis_lines.has(axis):
			continue
		var tip := next_id("pt")
		var line := next_id("ln")
		points[tip] = origin_at + (axis_dirs[axis] as Vector2) * AXIS_LENGTH
		pinned[tip] = true
		entities.append({"id": line, "type": "line", "start_point_id": origin_id, "end_point_id": tip, "construction": true})
		axis_lines[axis] = line
		axis_tips[axis] = tip


func _axis_locked(verb: String, path: String) -> bool:
	if verb == "POST" or verb == "GET" or not path.contains("/sketch/sketches/"):
		return false
	var id := path.get_file()
	return axis_lines.values().has(id) or axis_tips.values().has(id)


func handle(method: int, path: String, body) -> Dictionary:
	var verb: String = {HTTPClient.METHOD_POST: "POST", HTTPClient.METHOD_GET: "GET", HTTPClient.METHOD_DELETE: "DELETE", HTTPClient.METHOD_PATCH: "PATCH", HTTPClient.METHOD_PUT: "PUT"}[method]
	calls.append([verb + " " + path, body])
	if _axis_locked(verb, path):
		locked_attempts.append(verb + " " + path)
		return {"ok": false, "code": 422, "json": {"detail": {"type": "origin_geometry_locked", "message": "The axis is part of the sketch's origin.", "ids": [path.get_file()]}}, "error": "origin_geometry_locked"}
	if path.contains("/sketch-3d-features"):
		return _sketch_3d(verb, path, body)
	if verb == "DELETE" and sketches_3d.erase(path.get_file()):
		if track_rows:
			feature_rows[path.get_slice("/", 3)] = (feature_rows.get(path.get_slice("/", 3), []) as Array).filter(func(row): return row["id"] != path.get_file())
		return {"ok": true, "code": 204, "json": null, "error": ""}
	if verb == "POST" and path.ends_with("/points/merge"):
		return _merge_points(body["point_ids"])
	if verb == "PUT" and path.ends_with("/state"):
		return _restore_state(body)
	if fail != "" and path.contains(fail) and (verb == "POST" or verb == "PATCH"):
		return {"ok": false, "code": 422, "json": {"detail": "nope"}, "error": "nope"}
	if path == "/sketch/text-fonts":
		return _ok(text_fonts.duplicate(true))
	if path.contains("/sketch/sketches/") and (path.ends_with("/texts") or path.contains("/texts/")) and verb in ["POST", "PATCH"]:
		return _text_write(verb, path, body)
	if path.contains("/offset-groups/"):
		var group_id := path.get_file()
		if not offset_groups.has(group_id):
			return {"ok": false, "code": 404, "json": {"detail": "No such offset"}, "error": "No such offset"}
		if verb == "PATCH":
			if absf(float(body["distance"])) < 1e-9:
				return {"ok": false, "code": 400, "json": {"detail": "An offset can't be zero"}, "error": "An offset can't be zero"}
			offset_groups[group_id]["distance"] = float(body["distance"])
			return _ok({"converged": converge})
		if verb == "DELETE":
			offset_groups.erase(group_id)
			return {"ok": true, "code": 204, "json": null, "error": ""}
	if verb == "GET" and path.contains("/sketch/sketches/"):
		# F8: the per-family shape lists (the real routes carry structural_constraint_ids; this fake keeps none, so a drag is plain)
		var families := {"circles": "circle", "arcs": "arc", "ellipses": "ellipse", "ellipse-arcs": "ellipse_arc", "rectangles": "rectangle", "polygons": "polygon", "slots": "slot"}
		for route in families:
			if path.ends_with("/" + route):
				return _ok(entities.filter(func(e): return str(e.get("type", "")) == families[route]).map(func(e): return e.duplicate(true)))
	if verb == "GET" and path.ends_with("/features"):
		var listed: Array = feature_rows.get(path.get_slice("/", 3), [])
		if track_rows: # the row of a 3D sketch is its whole answer, as it is now
			listed = listed.map(func(row): return sketches_3d[row["id"]].answer(row["id"]) if sketches_3d.has(row["id"]) else row)
		return _ok(listed.duplicate(true) if track_rows else listed) # (the real backend answers with a fresh list: a tracking fake must not hand out the one it appends to)
	if verb == "POST" and path.contains("/sketch/sketches/") and (path.ends_with("/split-trim") or path.ends_with("/trim") or path.ends_with("/offset")):
		var kind := "circle" if path.contains("/circles/") else ("arc" if path.contains("/arcs/") else "line")
		if path.ends_with("/offset"):
			return _ok({kind: {"id": next_id("off")}})
		if path.ends_with("/split-trim") and split_trim_fails:
			return {"ok": false, "code": 422, "json": {"detail": "no crossings"}, "error": "no crossings"}
		if trim_fails:
			return {"ok": false, "code": 422, "json": {"detail": "no crossings"}, "error": "no crossings"}
		return _ok({"line1": {"id": "t1"}, "line2": {"id": "t2"}, "line": {"id": "t1"}, "arc": {"id": "t1"}})
	if verb == "POST" and path.contains("/sketch/sketches/") and (path.ends_with("/ellipses") or path.ends_with("/ellipse-arcs") or path.ends_with("/splines")):
		return _ok({"id": next_id("crv")})
	if verb == "GET" and path.contains("/sketch/sketches/") and path.ends_with("/preview") and path.contains("/texts/"):
		return _ok({"contours": [{"outer": [[0, 0], [5, 0], [5, 8], [0, 8]], "holes": []}]})
	if verb == "PATCH" and path.contains("/sketch/sketches/") and (path.contains("/ellipses/") or path.contains("/ellipse-arcs/") or path.contains("/splines/")):
		return _ok({"id": path.get_file()})
	if verb == "POST" and path.contains("/coarse-preview"):
		return _ok(coarse_bodies)
	if verb == "POST" and path == "/document/gear/preview" and body is Dictionary: # the standard-tooth circles of a gear (zero profile shift)
		var m := float(body["module"])
		var z := float(body["tooth_count"])
		var sign := -1.0 if str(body["gear_kind"]) == "internal" else 1.0
		return _ok({"gear_kind": body["gear_kind"], "pitch_radius": m * z / 2.0, "addendum_radius": m * (z + 2.0 * sign) / 2.0, "dedendum_radius": m * (z - 2.5 * sign) / 2.0, "warnings": []})
	if verb == "GET" and path.begins_with("/sketch/sketches/") and path.ends_with("/profile"):
		return _ok(profile_answer if not profile_answer.is_empty() else {"status": "no_loop", "open_chain": profile_open_chain, "loops": []})
	if verb == "PATCH" and path.contains("-features/"):
		var rows: Array = feature_rows.get(path.get_slice("/", 3), [])
		for row in rows:
			if row["id"] == path.get_file():
				for key in body:
					row[key] = body[key]
				# a replacement reference is re-measured by the real backend and its lost / moved flags go (backend/tests/test_reference_reattach_features.py)
				if body.has("edge_refs") or body.has("faces_to_remove") or body.has("mirror_plane") or body.has("face_refs") or body.has("edge_ref"):
					row["lost_references"] = []
					row["moved_references"] = []
					row["has_lost_reference"] = false
		return _ok({"id": path.get_file(), "warnings": feature_warnings})
	if verb == "GET" and path.ends_with("/cascade-preview"):
		if not cascade_preview:
			return {"ok": false, "code": 404, "json": null, "error": "no such route"}
		var id: String = path.get_slice("/", 5)
		return _ok({"feature_ids": [id] + load("res://scripts/design_table/build_tree.gd").dependents(feature_rows.get(path.get_slice("/", 3), []), id) + also_go})
	if verb == "DELETE" and path.ends_with("/cascade"):
		var owner := path.get_slice("/", 3)
		var rows: Array = feature_rows.get(owner, [])
		var BuildTree = load("res://scripts/design_table/build_tree.gd")
		var victim: String = path.get_slice("/", 5)
		var gone: Array = BuildTree.dependents(rows, victim)
		gone.append(victim)
		feature_rows[owner] = rows.filter(func(r): return not gone.has(r["id"]))
		return _ok({"deleted_feature_ids": gone, "deleted_sketch_ids": []})
	if verb == "POST" and path == "/document/new":
		occurrences.clear()
		created_parts.clear()
		return {"ok": true, "code": 201, "json": {"document_id": "doc1", "part_ids": []}, "error": ""}
	if verb == "POST" and path == "/document/parts":
		var part_id := next_id("part")
		created_parts.append({"id": part_id, "name": body["name"]})
		return {"ok": true, "code": 201, "json": {"id": part_id, "name": body["name"]}, "error": ""}
	if verb == "POST" and path.ends_with("/occurrences"):
		var owner := path.get_slice("/", 3)
		var rows: Array = occurrences.get(owner, [])
		rows.append({"id": body["id"], "resolved_part_id": body.get("resolved_part_id"), "name_override": body.get("name_override"), "transform": body.get("transform")})
		occurrences[owner] = rows
		return {"ok": true, "code": 201, "json": body, "error": ""}
	if verb == "DELETE" and path.contains("/occurrences/"):
		var owner := path.get_slice("/", 3)
		occurrences[owner] = (occurrences.get(owner, []) as Array).filter(func(o): return o["id"] != path.get_file())
		return {"ok": true, "code": 204, "json": null, "error": ""}
	if verb == "GET" and path.begins_with("/document/parts/") and path.count("/") == 3 and not path.contains("?"):
		var asked := path.get_file()
		return _ok({"id": asked, "hidden_feature_ids": (saved_hidden.get(asked, []) as Array).duplicate()})
	if verb == "PATCH" and path.ends_with("/visibility"):
		var of := path.get_slice("/", 3)
		var ids: Array = (saved_hidden.get(of, []) as Array).filter(func(id): return not (body["feature_ids"] as Array).has(id))
		saved_hidden[of] = ids + (body["feature_ids"] if body["hidden"] else [])
		return _ok({"hidden_feature_ids": saved_hidden[of]})
	if verb == "GET" and path.ends_with("/occurrences"):
		return _ok(occurrences.get(path.get_slice("/", 3), []))
	if verb == "POST" and path.ends_with("-features") and not path.ends_with("/create-plane-features"):
		var made := next_id("feat")
		if track_rows:
			var row: Dictionary = (body as Dictionary).duplicate(true) if body is Dictionary else {}
			row["id"] = made
			row["type"] = path.get_file().trim_suffix("-features").replace("-", "_")
			var owner_rows: Array = feature_rows.get(path.get_slice("/", 3), [])
			owner_rows.append(row)
			feature_rows[path.get_slice("/", 3)] = owner_rows
		return _ok({"id": made, "warnings": feature_warnings})
	if verb == "DELETE" and path.contains("/features/"):
		if track_rows:
			var owner_id := path.get_slice("/", 3)
			feature_rows[owner_id] = (feature_rows.get(owner_id, []) as Array).filter(func(r): return r["id"] != path.get_file())
		return _ok(null)
	if verb == "PATCH" and path.contains("/mates/"):
		return _ok({})
	if verb == "PATCH" and path.begins_with("/document/parts/") and path.count("/") == 3:
		return _ok({"id": path.get_file(), "name": body.get("name", "")})
	if verb == "POST" and path.ends_with("/mates"):
		return _ok({"id": next_id("mate")})
	if path.ends_with("/create-plane-features"):
		if plane_for.is_valid():
			var answer: Dictionary = plane_for.call(body)
			answer["id"] = "plane1"
			return _ok(answer)
		return _ok({"id": "plane1", "origin": [0, 0, 10], "normal": [0, 0, 1], "x_axis": [1, 0, 0], "y_axis": [0, 1, 0]})
	if verb == "GET" and path.contains("/sketch/sketches/") and path.count("/") == 3:
		if not origin:
			return {"ok": false, "code": 404, "json": null, "error": "no such route"}
		if origin_id == "":
			origin_id = next_id("pt")
			points[origin_id] = Vector2.ZERO
		if not axes.is_empty():
			make_axes()
		return _ok({"id": path.get_file(), "plane": sketch_plane, "origin_point_id": origin_id, "flip": sketch_flip, "rotation_quarter_turns": 0, "world_axis_lines": axis_lines})
	if path.ends_with("/features/sketch"):
		var made_sketch := {"id": "feat1", "sketch_id": "sk1", "plane_feature_id": body.get("plane_feature_id")}
		if body is Dictionary and str(body.get("origin", "")) == "auto":
			# Like the real route: "auto" is stored as a concrete origin (or none) and echoed with where it landed in the world.
			made_sketch["origin"] = {"point_ref": {"vertex_ref": {"body_id": "B", "shape_type": "vertex", "index": 0}, "sketch_point_ref": null}, "circle_centre_ref": null} if auto_origin is Array else null
			made_sketch["resolved_origin"] = auto_origin
		return _ok(made_sketch)
	if path.ends_with("/convert-entities/edge") and verb == "POST" and edge_ellipses.has("%s:%d" % [body["body_id"], int(body["edge_index"])]):
		var ellipse_key := "%s:%d" % [body["body_id"], int(body["edge_index"])]
		if not ellipse_made.has(ellipse_key):
			var spec: Dictionary = edge_ellipses[ellipse_key]
			var cid := next_id("pt")
			var mid := next_id("pt")
			var nid := next_id("pt")
			points[cid] = spec["c"]
			points[mid] = spec["c"] + Vector2(spec["a"], 0)
			points[nid] = spec["c"] + Vector2(0, spec["b"])
			for pid in [cid, mid, nid]:
				pinned[pid] = true
				if bool(body.get("reference", false)):
					reference_ids[pid] = true
			var eid := next_id("el")
			entities.append({"type": "ellipse", "id": eid, "center_point_id": cid, "major_point_id": mid, "minor_point_id": nid, "major_constraint_id": "", "minor_constraint_id": "", "construction": true})
			if bool(body.get("reference", false)):
				reference_ids[eid] = true
			ellipse_made[ellipse_key] = {"id": eid, "center_point_id": cid, "major_point_id": mid, "minor_point_id": nid}
		var made: Dictionary = ellipse_made[ellipse_key]
		var cpt: Dictionary = {"id": made["center_point_id"], "x": points[made["center_point_id"]].x, "y": points[made["center_point_id"]].y, "is_locked": true}
		return _ok({"ellipse": {"id": made["id"], "is_reference": reference_ids.has(made["id"])}, "start_point": cpt, "end_point": cpt, "center_point": cpt})
	if path.ends_with("/convert-entities/edge") and verb == "POST":
		var ekey := "%s:%d" % [body["body_id"], int(body["edge_index"])]
		var as_reference := bool(body.get("reference", false))
		if not edge_circles.has(ekey):
			if not edge_vertices_for.is_valid():
				return {"ok": false, "code": 422, "json": {"detail": "no such edge"}, "error": "no such edge"}
			var ends: Array = edge_vertices_for.call(str(body["body_id"]), int(body["edge_index"]))
			var chord_a := _vertex_point(str(body["body_id"]), int(ends[0]), as_reference)
			var chord_b := _vertex_point(str(body["body_id"]), int(ends[1]), as_reference)
			var chord := ""
			for existing in entities:
				if existing["type"] == "line" and [existing["start_point_id"], existing["end_point_id"]].has(chord_a) and [existing["start_point_id"], existing["end_point_id"]].has(chord_b):
					chord = existing["id"]
			if chord == "":
				chord = next_id("ln")
				entities.append({"type": "line", "id": chord, "start_point_id": chord_a, "end_point_id": chord_b, "construction": bool(body.get("construction", false))})
				if as_reference:
					reference_ids[chord] = true
			return {"ok": true, "code": 201, "json": {"line": {"id": chord, "start_point_id": chord_a, "end_point_id": chord_b, "construction": bool(body.get("construction", false)), "is_reference": reference_ids.has(chord)}, "start_point": _point_json(chord_a), "end_point": _point_json(chord_b)}, "error": ""}
		var shape: Dictionary = edge_circles[ekey]
		if circle_made.has(ekey):
			for existing in entities:
				if existing["id"] == circle_made[ekey]:
					var old_centre: String = existing["center_point_id"]
					var old_resp := {"id": old_centre, "x": points[old_centre].x, "y": points[old_centre].y, "is_locked": true}
					if existing["type"] == "circle":
						return {"ok": true, "code": 201, "json": {"circle": {"id": existing["id"], "center_point_id": old_centre, "radius_point_id": existing["radius_point_id"], "radius": shape["r"]}, "start_point": old_resp, "end_point": old_resp, "center_point": old_resp}, "error": ""}
					var old_start: String = existing["start_point_id"]
					var old_end: String = existing["end_point_id"]
					return {"ok": true, "code": 201, "json": {"arc": {"id": existing["id"], "center_point_id": old_centre, "start_point_id": old_start, "end_point_id": old_end}, "start_point": {"id": old_start, "x": points[old_start].x, "y": points[old_start].y, "is_locked": true}, "end_point": {"id": old_end, "x": points[old_end].x, "y": points[old_end].y, "is_locked": true}, "center_point": old_resp}, "error": ""}
		var centre_id := next_id("pt")
		var rim_id := next_id("pt")
		points[centre_id] = shape["c"]
		points[rim_id] = (shape["c"] as Vector2) + Vector2(float(shape["r"]), 0.0)
		pinned[centre_id] = true
		pinned[rim_id] = true
		ref_points["%s:c%d" % [body["body_id"], int(body["edge_index"])]] = centre_id
		var shape_id := next_id("ci" if bool(shape["full"]) else "ar")
		if bool(body.get("reference", false)):
			reference_ids[shape_id] = true
			reference_ids[centre_id] = true
			reference_ids[rim_id] = true
		var radius_k := next_id("k")
		# (the real route drops the provisional radius constraint of a converted shape, every point of which is pinned: it would only be redundant; the id stays on the entity)
		var centre_resp := {"id": centre_id, "x": points[centre_id].x, "y": points[centre_id].y, "is_locked": true}
		if bool(shape["full"]):
			entities.append({"type": "circle", "id": shape_id, "center_point_id": centre_id, "radius_point_id": rim_id, "radius_constraint_id": radius_k, "construction": bool(body.get("construction", false))})
			circle_made[ekey] = shape_id
			return {"ok": true, "code": 201, "json": {"circle": {"id": shape_id, "center_point_id": centre_id, "radius_point_id": rim_id, "radius": shape["r"]}, "start_point": centre_resp, "end_point": centre_resp, "center_point": centre_resp}, "error": ""}
		var end_id := next_id("pt")
		points[end_id] = (shape["c"] as Vector2) + Vector2(0.0, float(shape["r"]))
		pinned[end_id] = true
		entities.append({"type": "arc", "id": shape_id, "center_point_id": centre_id, "start_point_id": rim_id, "end_point_id": end_id, "radius_constraint_id": radius_k, "construction": bool(body.get("construction", false))})
		circle_made[ekey] = shape_id
		return {"ok": true, "code": 201, "json": {"arc": {"id": shape_id, "center_point_id": centre_id, "start_point_id": rim_id, "end_point_id": end_id}, "start_point": {"id": rim_id, "x": points[rim_id].x, "y": points[rim_id].y, "is_locked": true}, "end_point": {"id": end_id, "x": points[end_id].x, "y": points[end_id].y, "is_locked": true}, "center_point": centre_resp}, "error": ""}
	if verb == "GET" and path.ends_with("/external-references"):
		if reference_rows == null:
			return {"ok": false, "code": 404, "json": null, "error": "no such route"}
		return _ok(reference_rows)
	if verb == "POST" and path.contains("/external-references/") and path.ends_with("/reattach"):
		reattached.append([path.get_slice("/", path.count("/") - 1), body.get("body_id", ""), body.get("vertex_index", body.get("edge_index", -1))])
		return _ok({"id": path.get_slice("/", path.count("/") - 1), "x": 0.0, "y": 0.0, "is_locked": true})
	if verb == "POST" and path.contains("/external-references/") and path.ends_with("/confirm"):
		confirmed.append(path.get_slice("/", path.count("/") - 1))
		return _ok({"id": path.get_slice("/", path.count("/") - 1), "x": 0.0, "y": 0.0, "is_locked": true})
	if path.ends_with("/convert-entities/vertex") and verb == "POST":
		var vid := _vertex_point(str(body["body_id"]), int(body["vertex_index"]), bool(body.get("reference", false)))
		return _ok(_point_json(vid))
	if path.ends_with("/convert-entities/face") and verb == "POST":
		var fkey := "%s:%d" % [body["body_id"], int(body["face_index"])]
		var as_ref := bool(body.get("reference", false))
		if face_made.has(fkey):
			return _ok(face_made[fkey])
		if face_axes.has(fkey):
			var axis_id := next_id("pt")
			points[axis_id] = face_axes[fkey]
			pinned[axis_id] = true
			if as_ref:
				reference_ids[axis_id] = true
			face_made[fkey] = {"kind": "centre", "center_point": _point_json(axis_id)}
			return _ok(face_made[fkey])
		if face_lines.has(fkey):
			var fa := _vertex_point(str(body["body_id"]), int(face_lines[fkey][0]), as_ref)
			var fb := _vertex_point(str(body["body_id"]), int(face_lines[fkey][1]), as_ref)
			var fline := next_id("ln")
			entities.append({"type": "line", "id": fline, "start_point_id": fa, "end_point_id": fb, "construction": true})
			if as_ref:
				reference_ids[fline] = true
			face_made[fkey] = {"kind": "line", "line": {"id": fline, "start_point_id": fa, "end_point_id": fb, "construction": true, "is_reference": as_ref}, "start_point": _point_json(fa), "end_point": _point_json(fb)}
			return _ok(face_made[fkey])
		return {"ok": false, "code": 422, "json": {"detail": {"type": "face_not_perpendicular"}}, "error": "face_not_perpendicular"}
	if path.ends_with("/points") and verb == "POST":
		var id := next_id("pt")
		points[id] = Vector2(body["x"], body["y"])
		return _ok({"id": id, "x": body["x"], "y": body["y"], "is_locked": false})
	if path.contains("/reference-dimensions/") and verb == "DELETE":
		reference_dimensions.erase(path.get_file())
		_prune_reference_helpers()
		return _ok({})
	if path.contains("/constraints/") and path.ends_with("/label") and verb == "DELETE":
		var dk: String = path.get_base_dir().get_file()
		if cons.has(dk):
			var kept_show: Variant = (cons[dk].get("label", {}) as Dictionary).get("show") if cons[dk].get("label") is Dictionary else null
			cons[dk].erase("label")
			if kept_show != null:
				cons[dk]["label"] = {"show": kept_show} # DELETE .../label clears the placement and keeps the saved reading (F4, decision 10)
		return _ok({})
	if verb == "DELETE":
		var tail: String = path.get_file()
		points.erase(tail)
		for e in entities:
			if e["id"] == tail and e["type"] == "rectangle": # the real backend takes a rectangle's lines with it
				var corners: Array = e["corner_point_ids"]
				entities = entities.filter(func(x): return not (x["type"] == "line" and x["start_point_id"] in corners and x["end_point_id"] in corners))
				break
		entities = entities.filter(func(e): return e["id"] != tail)
		cons.erase(tail)
		_prune_reference_helpers()
		return _ok({"pruned_point_ids": []})
	if path.ends_with("/lines"):
		var id := next_id("ln")
		entities.append({"type": "line", "id": id, "start_point_id": body["start_point_id"], "end_point_id": body["end_point_id"], "construction": bool(body.get("construction", false))})
		return _ok({"id": id})
	if path.ends_with("/rectangles"):
		var id := next_id("rc")
		var c: Array = body["corner_point_ids"]
		for i in 4:
			entities.append({"type": "line", "id": next_id("ln"), "start_point_id": c[i], "end_point_id": c[(i + 1) % 4], "construction": false})
		entities.append({"type": "rectangle", "id": id, "corner_point_ids": c})
		return _ok({"id": id})
	if path.ends_with("/circles"):
		var id := next_id("ci")
		var k := next_id("k")
		cons[k] = {"type": "distance", "id": k, "point_a_id": body["center_point_id"], "point_b_id": body["radius_point_id"], "distance": 1.0, "orientation": "linear", "provisional": true}
		entities.append({"type": "circle", "id": id, "center_point_id": body["center_point_id"], "radius_point_id": body["radius_point_id"], "radius_constraint_id": k})
		return _ok({"id": id})
	if path.ends_with("/arcs"):
		var id := next_id("ar")
		var end_id: String = body.get("end_point_id", "")
		if end_id == "":
			end_id = next_id("pt")
			points[end_id] = Vector2(1, 1)
		var k := next_id("k")
		entities.append({"type": "arc", "id": id, "center_point_id": body["center_point_id"], "start_point_id": body["start_point_id"], "end_point_id": end_id, "radius_constraint_id": k})
		return _ok({"id": id})
	if path.ends_with("/slots"):
		var id := next_id("sl")
		entities.append({"type": "slot", "id": id, "center1_point_id": body["center1_point_id"], "center2_point_id": body["center2_point_id"], "radius": body["radius"]})
		return _ok({"id": id})
	if path.ends_with("/polygons"):
		var id := next_id("pg")
		entities.append({"type": "polygon", "id": id, "center_point_id": body["center_point_id"], "vertex_point_ids": [body["first_vertex_point_id"]]})
		return _ok({"id": id})
	if path.ends_with("/constraints") and verb == "POST":
		var refused: String = str(redundant.call(body)) if redundant.is_valid() and (body as Dictionary).get("number") == null else ""
		if refused != "":
			var words := "Already defined by other dimensions or relations" if refused == "dimension" else "Already implied"
			return {"ok": false, "code": 422, "json": {"detail": {"type": "redundant_constraint", "kind": refused, "message": words}}, "error": "redundant_constraint"}
		var id := next_id("k")
		var c: Dictionary = body.duplicate()
		c["id"] = id
		cons[id] = c
		return _ok(c)
	if verb == "PATCH" and (path.contains("/lines/") or path.contains("/circles/") or path.contains("/arcs/")):
		for e in entities:
			if e["id"] == path.get_file():
				e["construction"] = bool(body.get("construction", e.get("construction", false)))
		return _ok({"id": path.get_file()})
	if path.contains("/constraints/") and path.ends_with("/label") and verb == "PUT":
		var lk: String = path.get_base_dir().get_file()
		if not cons.has(lk):
			return {"ok": false, "code": 404, "json": {"detail": "no such constraint"}, "error": "no such constraint"}
		# the real backend (F4): the placement numbers and `show` are independent: a PUT with one of them keeps the other
		var merged: Dictionary = (cons[lk].get("label", {}) as Dictionary).duplicate() if cons[lk].get("label") is Dictionary else {}
		if (body as Dictionary).has("show") and not ((body as Dictionary).has("offset") or (body as Dictionary).has("along") or (body as Dictionary).has("angle") or (body as Dictionary).has("leg") or (body as Dictionary).has("radius")):
			merged["show"] = body["show"]
		else:
			var show_kept: Variant = merged.get("show")
			merged = (body as Dictionary).duplicate()
			if show_kept != null and not merged.has("show"):
				merged["show"] = show_kept
		cons[lk]["label"] = merged
		return _ok({})
	if path.contains("/constraints/") and verb == "PATCH":
		var k: String = path.get_file()
		if str(cons[k].get("type", "")) in ["angle", "horizontal_angle", "point_angle"]:
			cons[k]["angle_degrees"] = body["value"]
		else:
			cons[k]["distance"] = body["value"]
		if body.has("quadrant"):
			cons[k]["quadrant"] = body["quadrant"]
		cons[k]["provisional"] = false
		return _ok({"converged": converge})
	if path.ends_with("/solve-and-refresh"):
		last_solve_body = body
		if body is Dictionary:
			for u in (body as Dictionary).get("point_updates", []): # the drop's wish (S10): written before the "solve"
				if points.has(str(u["id"])) and not pinned.has(str(u["id"])):
					points[str(u["id"])] = Vector2(float(u["x"]), float(u["y"]))
		var plist: Array = []
		for id in points:
			plist.append({"id": id, "x": points[id].x, "y": points[id].y, "is_locked": pinned.has(id), "is_reference": reference_ids.has(id)})
		var has_loop := entities.any(func(e): return e["type"] in ["rectangle", "circle", "polygon", "slot"])
		var solve := {"converged": converge, "dof": dof_answer, "solver_reported_failed_constraint_ids": failed_ids}
		if send_freedom:
			solve["dof_is_lower_bound"] = dof_is_lower_bound
			if body is Dictionary and (body as Dictionary).get("freedom", true) == false:
				solve["free_point_ids"] = null # the real backend: an opted-out solve answers no set (the client keeps its last one)
			elif free_ids is Array:
				solve["free_point_ids"] = free_ids
			else:
				var free_default: Array = []
				for id in points:
					if str(id) != origin_id and not pinned.has(id):
						free_default.append(id)
				solve["free_point_ids"] = free_default
		return _ok({"solve": solve, "points": plist, "constraints": cons.values(), "profile": {"status": "closed_loop" if has_loop else "no_loop", "open_chain": profile_open_chain and not has_loop}, "reference_dimensions": _reference_dimension_rows(), "offset_groups": offset_groups.values()})
	if path.ends_with("/export") and export_fails:
		return {"ok": false, "code": 500, "json": null, "error": "server error"}
	if path.ends_with("/export"):
		var exported := {"entities": entities, "reference_ids": reference_ids.keys(), "reference_dimensions": _reference_dimension_rows()}
		var snap: Variant = JSON.parse_string(_snapshot()) # the real export is the sketch's whole native state (what PUT .../state takes back), the entity list among it
		for key in ["id", "rotation_quarter_turns", "flip", "points", "constraints"]:
			exported[key] = (snap as Dictionary)[key]
		if not axis_lines.is_empty():
			exported["world_axis_lines"] = axis_lines # (written only when not empty, as the native format does)
		if not offset_groups.is_empty():
			exported["offset_groups"] = offset_groups.values() # (so is this: the native format writes it only when there are some)
		return _ok(exported)
	if path.ends_with("/reference-dimensions") and verb == "POST":
		for existing in reference_dimensions.values():
			if existing["kind"] == body["kind"] and existing["refs"] == body["refs"]:
				return _ok(_reference_dimension_row(existing))
		var rid := next_id("rd")
		reference_dimensions[rid] = {"id": rid, "kind": body["kind"], "refs": (body["refs"] as Array).duplicate(true)}
		return {"ok": true, "code": 201, "json": _reference_dimension_row(reference_dimensions[rid]), "error": ""}
	return {"ok": false, "code": 404, "json": null, "error": "unrouted " + path}

func _snapshot() -> String:
	## The sketch as the JSON TEXT a real merge returns as `before` (integers stay integers: the text is sent back unchanged).
	var pts := {}
	for id in points:
		pts[id] = [points[id].x, points[id].y]
	var snap := {"id": "sk1", "rotation_quarter_turns": 0, "flip": false, "points": pts, "entities": entities, "constraints": cons}
	if not offset_groups.is_empty():
		snap["offset_groups"] = offset_groups.values()
	return JSON.stringify(snap)


func _restore_state(body) -> Dictionary:
	restores += 1
	var data: Variant = JSON.parse_string(str(body))
	if not (data is Dictionary):
		return {"ok": false, "code": 422, "json": {"detail": "Invalid sketch file: not an object"}, "error": "Invalid sketch file"}
	points.clear()
	for id in data["points"]:
		points[id] = Vector2(float(data["points"][id][0]), float(data["points"][id][1]))
	entities = data["entities"]
	cons = data["constraints"]
	offset_groups.clear()
	for g in data.get("offset_groups", []): # (a snapshot without the key restores a sketch with no groups, as the native format reads it)
		offset_groups[str(g["id"])] = g
	return _ok({"id": "sk1"})


func _ids_in(d: Dictionary) -> Array:
	var out: Array = []
	for key in d:
		if key == "id" or key == "type":
			continue
		var value = d[key]
		if value is String:
			out.append(value)
		elif value is Array:
			for item in value:
				if item is String:
					out.append(item)
	return out


func _merge_points(ids: Array) -> Dictionary:
	## The real route's behaviour on this fake's model: the point kept is a pinned one, else the one with the most constraints, else the first; the others'
	## references move to it (every string in an entity or constraint); a coincident between the same point twice goes; two points of one entity are refused.
	if merge_refusal != null:
		return {"ok": false, "code": 400, "json": {"detail": merge_refusal}, "error": "merge_refused"}
	for e in entities:
		var inside: Array = _ids_in(e).filter(func(i): return ids.has(i))
		var seen := {}
		for i in inside:
			seen[i] = true
		if seen.size() >= 2:
			return {"ok": false, "code": 400, "json": {"detail": {"type": "merge_refused", "reason": "same_entity", "message": "These points both belong to the same %s: merging them would collapse it." % e["type"], "ids": [e["id"]]}}, "error": "merge_refused"}
	var order: Array = ids.duplicate()
	var count := func(pid: String) -> int:
		var n := 0
		for cid in cons:
			if cons[cid].get("provisional", false) == true:
				continue
			if cons[cid].get("type", "") == "coincident" and ids.has(cons[cid].get("point_a_id", "")) and ids.has(cons[cid].get("point_b_id", "")):
				continue
			if _ids_in(cons[cid]).has(pid):
				n += 1
		return n
	order.sort_custom(func(a, b) -> bool:
		if pinned.has(a) != pinned.has(b):
			return pinned.has(a)
		var ca: int = count.call(a)
		var cb: int = count.call(b)
		if ca != cb:
			return ca > cb
		return ids.find(a) < ids.find(b))
	var keep: String = order[0]
	var before := _snapshot()
	var dropped: Array = []
	for group in [entities, cons.values()]:
		for item in group:
			for key in item.keys():
				if key == "id" or key == "type":
					continue
				var value = item[key]
				if value is String and ids.has(value) and value != keep:
					item[key] = keep
				elif value is Array:
					item[key] = value.map(func(v): return keep if v is String and ids.has(v) and v != keep else v)
	for cid in cons.keys():
		var c: Dictionary = cons[cid]
		if c.get("type", "") == "coincident" and c.get("point_a_id", "") == c.get("point_b_id", ""):
			cons.erase(cid)
			dropped.append(cid)
	for pid in order.slice(1):
		points.erase(pid)
	return _ok({"kept_id": keep, "absorbed_ids": order.slice(1), "dropped_constraint_ids": dropped, "dropped_reference_dimension_ids": [], "converged": true, "before": before})


func _reference_dimension_rows() -> Array:
	return reference_dimensions.values().map(func(d): return _reference_dimension_row(d))


func _reference_dimension_row(d: Dictionary) -> Dictionary:
	## {id, kind, refs, value}: the value as the real backend computes it from where the points are now.
	var out: Dictionary = d.duplicate(true)
	out["value"] = _reference_dimension_value(d)
	return out


func _reference_dimension_value(d: Dictionary) -> Variant:
	var refs: Array = d["refs"]
	var types: Array = refs.map(func(r): return r["type"])
	var ids: Array = refs.map(func(r): return r["id"])
	match str(d["kind"]):
		"radius", "diameter":
			for e in entities:
				if e["id"] == ids[0] and points.has(e["center_point_id"]):
					var far: String = e.get("radius_point_id", e.get("start_point_id", ""))
					var r: float = (points[e["center_point_id"]] as Vector2).distance_to(points[far])
					return r if d["kind"] == "radius" else r * 2.0
			return null
		"distance", "horizontal", "vertical":
			var a: Vector2
			var b: Vector2
			if types == ["point", "point"] and points.has(ids[0]) and points.has(ids[1]):
				a = points[ids[0]]
				b = points[ids[1]]
			elif types == ["line"]:
				for e in entities:
					if e["id"] == ids[0]:
						a = points[e["start_point_id"]]
						b = points[e["end_point_id"]]
			elif types.has("point") and types.has("line"):
				var p: Vector2 = points[ids[types.find("point")]]
				for e in entities:
					if e["id"] == ids[types.find("line")]:
						return (Geometry2D.get_closest_point_to_segment(p, points[e["start_point_id"]], points[e["end_point_id"]])).distance_to(p) # (the real one is to the infinite line; the fake's lines are used within their length)
				return null
			else:
				return null
			return {"distance": a.distance_to(b), "horizontal": absf(b.x - a.x), "vertical": absf(b.y - a.y)}[str(d["kind"])]
	return 0.0


func _vertex_point(body_id: String, index: int, as_reference: bool) -> String:
	## The pinned point for a body vertex (idempotent, like the real route); flagged as a helper only when it is made for the first time and asked for as one.
	var vkey := "%s:%d" % [body_id, index]
	if not ref_points.has(vkey):
		var rid := next_id("pt")
		points[rid] = vertex_positions.get(vkey, Vector2(float(index), 0.0))
		ref_points[vkey] = rid
		pinned[rid] = true
		if as_reference:
			reference_ids[rid] = true
	elif not as_reference:
		reference_ids.erase(ref_points[vkey]) # an ordinary convert takes a helper over as real geometry
	return ref_points[vkey]


func _point_json(id: String) -> Dictionary:
	return {"id": id, "x": points[id].x, "y": points[id].y, "is_locked": pinned.has(id), "is_reference": reference_ids.has(id)}


func _prune_reference_helpers() -> void:
	## The real backend's Sketch.prune_unused_reference_helpers, coarsely: a flagged shape whose points no constraint and no unflagged shape uses goes, then the flagged points nothing holds.
	var changed := true
	while changed:
		changed = false
		for e in entities.duplicate():
			if not reference_ids.has(e["id"]) or not (e["type"] in ["line", "circle", "arc"]):
				continue
			var own: Array = [e.get("start_point_id", ""), e.get("end_point_id", ""), e.get("center_point_id", ""), e.get("radius_point_id", "")]
			var used := false
			for rd in reference_dimensions.values():
				for r in rd["refs"]:
					if own.has(str(r["id"])) or str(r["id"]) == e["id"]:
						used = true
			for k in cons.values():
				for key in ["point_id", "point_a_id", "point_b_id", "line_id", "start_point_id"]:
					if own.has(str(k.get(key, "x"))) or str(k.get(key, "")) == e["id"]:
						used = true
			for other in entities:
				if other["id"] != e["id"] and not reference_ids.has(other["id"]):
					for key in ["start_point_id", "end_point_id", "center_point_id", "radius_point_id"]:
						if own.has(str(other.get(key, "x"))):
							used = true
			if not used:
				entities = entities.filter(func(x): return x["id"] != e["id"])
				reference_ids.erase(e["id"])
				changed = true
		for id in points.keys():
			if not reference_ids.has(id):
				continue
			var held := false
			for rd in reference_dimensions.values():
				for r in rd["refs"]:
					if str(r["id"]) == id:
						held = true
			for e in entities:
				for key in ["start_point_id", "end_point_id", "center_point_id", "radius_point_id"]:
					if str(e.get(key, "x")) == id:
						held = true
			for k in cons.values():
				for key in ["point_id", "point_a_id", "point_b_id"]:
					if str(k.get(key, "x")) == id:
						held = true
			if not held:
				points.erase(id)
				reference_ids.erase(id)
				changed = true


func _sketch_3d(verb: String, path: String, body) -> Dictionary:
	var rest := path.get_slice("/sketch-3d-features", 1).split("/", false)
	var id: String = "" if rest.is_empty() else rest[0]
	var call := "create" if id == "" else ("get" if rest.size() == 1 else rest[1])
	assert(verb == {"create": "POST", "get": "GET", "edit": "POST", "state": "PUT"}[call])
	var trouble: Variant = trouble_3d.call(call) if trouble_3d.is_valid() else null
	if trouble != null and not trouble.get("done", false):
		return trouble["answer"]
	if call == "create":
		id = next_id("sketch3d")
		sketches_3d[id] = FakeSketch3D.new(FakeSketch3D.State.from_json(JSON.parse_string(JSON.stringify(body["state"], "", false, true))) if body is Dictionary and body.has("state") else null)
		if track_rows:
			feature_rows.get_or_add(path.get_slice("/", 3), []).append({"id": id, "type": "sketch_3d"})
	if not sketches_3d.has(id):
		return {"ok": false, "code": 404, "json": {"detail": "Unknown feature"}, "error": "Unknown feature"}
	var sketch: FakeSketch3D = sketches_3d[id]
	var made := {}
	if call == "edit":
		made = sketch.edit(body["steps"])
		if made.has("type"):
			return {"ok": false, "code": 422, "json": {"detail": made}, "error": str(made["type"])}
	elif call == "state":
		sketch.state = FakeSketch3D.State.from_json(JSON.parse_string(JSON.stringify(body["state"], "", false, true)))
	return trouble["answer"] if trouble != null else _ok(sketch.answer(id, made))


func _text_write(verb: String, path: String, body) -> Dictionary:
	## POST .../texts and PATCH .../texts/{id}: the text is kept in `entities`, so the export shows it as it now is.
	var kept: Variant = null
	for e in entities:
		if verb == "PATCH" and str(e.get("id", "")) == path.get_file():
			kept = e
	var content: String = body.get("content", kept["content"] if kept != null else "")
	if content.contains(no_glyph) and (body.has("content") or body.has("font")):
		var json := {"detail": {"type": "text_unsupported_characters", "characters": [no_glyph], "message": "This font has no %s." % no_glyph}}
		return {"ok": false, "code": 422, "json": json, "error": CadApi.error_text(json)}
	if verb == "PATCH":
		if kept != null:
			(kept as Dictionary).merge(body, true)
		return _ok({"id": path.get_file()})
	var made: Dictionary = (body as Dictionary).duplicate()
	made.merge({"type": "text", "id": next_id("txt")})
	entities.append(made)
	return _ok({"id": made["id"]})


func _ok(json) -> Dictionary:
	return {"ok": true, "code": 200, "json": json, "text": JSON.stringify(json), "error": ""}

func paths() -> Array:
	return calls.map(func(c): return c[0])

func count(fragment: String) -> int:
	return paths().filter(func(p): return p.contains(fragment)).size()


