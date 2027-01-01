extends RefCounted
## The frames (fabrications) of one part as a server has them, after `FakeFabrications` of the flat app's tests: only which members there are is worked out here, each a
## box. It looks like cad_api.gd (`request`), and fake_cad.gd hands it the calls that are its own. The real thing is tests/e2e_design_table_fabrication.gd.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FIXTURES := "res://tests/fixtures/fabrication/%s.json"

var backend_url := "fake://frames"
var frames := {} ## feature id -> its state
var calls: Array = [] ## every call that changes something, with how many sources it sent: "create 1", "state 3"
var lines_of: Callable = func(_sketch: String) -> Array: return [] ## the lines of a whole sketch that can be members
var place_of: Callable = func(_line: String) -> Array: return [[0, 0, 0], [500, 0, 0]] ## where "<sketch>/<line>", or the id of an edge's source, runs
var sketch_of := {} ## the id of a 2D sketch -> its feature
var corners: Array = [] ## where members meet, whichever of them there are: {ends, at, kind, order}
var kinds: Array = ["mitre", "through", "open"]
var warnings: Array = []
var bent: Array = [] ## members that are one piece with others
var also_go: Array = [] ## what is built on a frame
var lost: Array = [] ## "preview" and "delete" (taking a frame away): done, but not answered
var places: Array = [] ## before which feature each frame was made: "" at the end
var listed: Array = [] ## what the cut list was asked for
var meshed: Array = [] ## what was asked of POST .../mesh
var before := Callable() ## (call) -> null for the usual, or an answer in its place; it may wait
var after := Callable() ## the same, when the change has been saved
var no_answer := {"ok": false, "code": 0, "json": null, "error": "network error (result 4)"}
var _made := 0


static func fixture(name: String) -> Dictionary:
	return JSON.parse_string(FileAccess.get_file_as_string(FIXTURES % name))


static func ok(json: Variant, code := 200) -> Dictionary:
	return {"ok": true, "code": code, "json": JSON.parse_string(JSON.stringify(json)), "error": ""}


static func refusal(detail: Variant, code := 422) -> Dictionary:
	return {"ok": false, "code": code, "json": {"detail": detail}, "error": str(detail)}


static func box(from: Vector3, to: Vector3, half := 25.0) -> Dictionary:
	## The mesh of a bar with a square section, as the server sends one.
	var way := (to - from).normalized()
	var side := way.cross(Vector3.RIGHT if absf(way.x) < 0.9 else Vector3.UP).normalized() * half
	var up := side.cross(way).normalized() * half
	var ring := [side + up, side - up, -side - up, -side + up]
	var out := {"vertices": [], "normals": [], "triangle_indices": [], "edges": []}
	var face := func(corner: Array) -> void:
		var n: Vector3 = (corner[1] - corner[0]).cross(corner[2] - corner[0]).normalized()
		var at: int = out["vertices"].size()
		for p in corner:
			out["vertices"].append([p.x, p.y, p.z])
			out["normals"].append([n.x, n.y, n.z])
		out["triangle_indices"].append_array([[at, at + 1, at + 2], [at, at + 2, at + 3]])
	for i in 4:
		var p: Vector3 = ring[i]
		var q: Vector3 = ring[(i + 1) % 4]
		face.call([from + p, from + q, to + q, to + p])
		for pair in [[from + p, to + p], [from + p, from + q], [to + p, to + q]]:
			out["edges"].append_array([pair[0].x, pair[0].y, pair[0].z, pair[1].x, pair[1].y, pair[1].z])
	face.call([from + ring[3], from + ring[2], from + ring[1], from + ring[0]])
	face.call([to + ring[0], to + ring[1], to + ring[2], to + ring[3]])
	return out


func feature(id: String) -> Dictionary:
	var stored := FrameState.new(frames[id])
	var members := {}
	var lost := []
	var sources := stored.sources()
	for i in sources.size():
		var s: Dictionary = sources[i]
		var names := []
		if FrameState.whole_sketch_of(s) != "":
			for l in lines_of.call(FrameState.whole_sketch_of(s)):
				if not FrameState.excepted(s).has(l):
					names.append("%s/%s" % [FrameState.whole_sketch_of(s), l])
		elif s["line"].get("edge_ref") != null:
			names = [str(s["id"])]
		elif s["line"].get("sketch_id") != null:
			names = ["%s/%s" % [sketch_of.get(s["line"]["sketch_id"], "of-" + s["line"]["sketch_id"]), s["line"]["entity_id"]]]
		else:
			names = ["%s/%s" % [s["line"]["sketch_3d_feature_id"], s["line"]["sketch_3d_line_id"]]]
		for line in names:
			var at: Variant = place_of.call(line)
			if at == null:
				lost.append("state.sources[%d].line" % i)
				continue
			var m := FrameState.member_id(line)
			var own: Variant = stored.choice_of(m).get("section")
			var length := Vector3(at[0][0], at[0][1], at[0][2]).distance_to(Vector3(at[1][0], at[1][1], at[1][2]))
			members[m] = {"id": m, "line_ids": [m], "body_id": "%s#%s" % [id, m], "source_id": s["id"], "section": s["section"] if own == null else own, "start": at[0], "end": at[1], "up": [0, 1, 0],
					"length_mm": length, "mass_kg": length * 0.004, "item": null, "ends": []}
	var state := frames[id].duplicate(true) as Dictionary
	state["members"] = state.get("members", {})
	for m in members:
		if not state["members"].has(m):
			state["members"][m] = {"section": null, "up": [0.0, 1.0, 0.0], "turn": 0.0, "mirror": false, "anchor": 5, "shift": [0.0, 0.0]}
	var joints := _joints(stored, members)
	for piece in bent:
		if piece.all(func(m: String) -> bool: return members.has(m)):
			members[piece[0]]["line_ids"] = piece
			for m in piece.slice(1):
				members.erase(m)
	var reasons := {}
	for path in lost:
		reasons[path] = "line_missing"
	return {"type": "fabrication", "id": id, "state": state, "unsaved_up": false, "members": members.values(), "joints": joints,
			"warnings": warnings + lost.map(func(_p: String) -> Dictionary: return {"code": "line_lost", "message": "Its line is gone, so this member is left out", "member_ids": [], "ends": []}),
			"has_lost_reference": not lost.is_empty(), "lost_references": lost, "reference_reasons": reasons, "locked": false, "produces": "body"}


func _joints(state: FrameState, members: Dictionary) -> Array:
	var out := []
	for corner in corners:
		var ends: Array = corner["ends"].filter(func(e: String) -> bool: return members.has(FrameState.member_of_end(e)))
		if ends.size() < 2:
			continue
		var joint := {"ends": ends, "at": corner["at"], "kind": corner["kind"], "order": corner.get("order"), "radius": null, "gap": state.gap(), "chosen": false, "possible": kinds}
		for j in state.joints():
			if ends.all(j["ends"].has):
				joint["kind"] = j["kind"]
				joint["order"] = j["order"] if j.get("order") != null else joint["order"]
				joint["radius"] = j.get("radius")
				joint["gap"] = j["gap"] if j.get("gap") != null else joint["gap"]
				joint["chosen"] = true
		out.append(joint)
	return out


func is_mine(path: String) -> bool:
	return path.begins_with("/document/sections") or path.contains("/fabrication-features") or path.ends_with("/cut-list") or path.ends_with("/mesh") \
			or path.contains("/features/") and frames.has(path.get_slice("/features/", 1).get_slice("/", 0))


func request(method: int, path: String, body: Variant = null) -> Dictionary:
	if path.ends_with("/features"):
		return ok(frames.keys().map(feature))
	return await handle(method, path, null if body == null else JSON.parse_string(JSON.stringify(body)))


func handle(method: int, path: String, body: Variant) -> Dictionary:
	if path.ends_with("/document/sections"):
		return ok(fixture("sections"))
	if path.ends_with("/sections/outline"):
		return ok(fixture("frames")["angle_outline"] if body["shape"] == "angle" else fixture("answers")["outline"])
	if path.ends_with("/cut-list"):
		listed.append(body)
		return ok(fixture("frames")["cut_list_short" if body["stock_mm"] < 1200 else "cut_list"])
	if path.ends_with("/mesh"):
		meshed.append(body)
		return ok(_meshes(body))
	if path.contains("/cascade"):
		var id := path.get_slice("/features/", 1).get_slice("/", 0)
		var is_lost := lost.has("delete" if method == HTTPClient.METHOD_DELETE else "preview")
		if method == HTTPClient.METHOD_DELETE:
			calls.append("delete")
			if not frames.has(id):
				return refusal("Unknown feature", 404)
			frames.erase(id)
		if is_lost:
			return no_answer
		return ok({"feature_ids": [id] + also_go, "deleted_feature_ids": [id] + also_go})
	if path.contains("/features/") and method == HTTPClient.METHOD_DELETE: # the last feature (the table's Undo)
		calls.append("delete")
		frames.erase(path.get_file())
		return ok({"id": path.get_file()})
	var place := path.get_slice("insert_before=", 1) if path.contains("insert_before=") else ""
	path = path.get_slice("?", 0)
	var rest := path.get_slice("/fabrication-features", 1).split("/", false)
	var id: String = "" if rest.is_empty() else rest[0]
	if rest.size() == 2 and rest[1] == "joint-options":
		return _options(id, body["ends"])
	if method == HTTPClient.METHOD_GET:
		return ok(feature(id)) if frames.has(id) else refusal("Unknown feature", 404)
	var call := "%s %d" % ["create" if id == "" else "state", body["state"]["sources"].size()]
	calls.append(call)
	var instead: Variant = await before.call(call) if before.is_valid() else null
	if instead != null:
		return instead
	if id == "" and body["state"]["sources"].is_empty():
		return refusal({"type": "no_lines"})
	if id != "" and not frames.has(id):
		return refusal("Unknown feature", 404)
	if id == "":
		_made += 1
		places.append(place)
		id = "frame-%d" % _made
	frames[id] = body["state"]
	instead = await after.call(call) if after.is_valid() else null
	return ok(feature(id)) if instead == null else instead


func _options(id: String, ends: Array) -> Dictionary:
	var out := []
	for j in feature(id)["joints"]:
		if ends.all(j["ends"].has):
			for kind in kinds:
				var bodies := []
				for e in j["ends"]:
					var at := Vector3(j["at"][0], j["at"][1], j["at"][2])
					var m := FrameState.member_of_end(e)
					for one in feature(id)["members"]:
						if one["id"] == m:
							var a := Vector3(one["start"][0], one["start"][1], one["start"][2])
							var b := Vector3(one["end"][0], one["end"][1], one["end"][2])
							var way := (b - a if at.distance_to(a) < at.distance_to(b) else a - b).normalized()
							bodies.append({"member_id": m, "mesh": box(at, at + way * 150.0)})
				out.append({"ends": j["ends"], "kind": kind, "order": j["order"] if kind == "through" else null, "radius": null, "chosen": kind == j["kind"], "warnings": [], "bodies": bodies})
	return ok(out)


func _meshes(asked: Dictionary) -> Array:
	var out := []
	for id in frames:
		if asked.get("rollback_excluded_feature_ids", []).has(id):
			continue
		var f := feature(id)
		for m in f["members"]:
			# (a member's shape changes with its section, what is chosen for it and the joints at its ends)
			var key := JSON.stringify([m["id"], m["section"], f["state"]["members"][m["id"]], f["joints"].filter(func(j: Dictionary) -> bool: return j["ends"].any(func(e: String) -> bool: return e.begins_with(m["id"])))]).md5_text()
			var held: bool = asked.get("known", []).has(key)
			out.append({"body_id": m["body_id"], "source": "computed", "name": "Member", "mesh_key": key, "hidden": false,
					"mesh": null if held else box(Vector3(m["start"][0], m["start"][1], m["start"][2]), Vector3(m["end"][0], m["end"][1], m["end"][2]))})
	return out
