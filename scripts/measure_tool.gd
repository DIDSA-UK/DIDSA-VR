extends Node
## Milestone 4's last assembly tool, "Measurements": laser-pick 1-2 vertex/
## edge/face entities (an edge or vertex when the laser is on one: see topology_pick.gd) and query DIDSA-CAD's real, stateless
## POST /parts/{part_id}/measure endpoint (app.document.measure.measure) -
## the same one the flat app's own Measure panel uses
## (client/lib/viewport3d/measurement_panel.dart), never a VR-only
## representation. Unlike Mates, this never creates or persists anything
## (that module's own docstring: "no Feature, no undo/redo entry"), so
## there is no separate create step - picking the first entity queries and
## shows a single-entity result immediately; picking a second re-queries
## for the two-entity relationship (distance, delta, and - when detected -
## axis/normal distance and parallelism) right away.
##
## Same picking substrate as mates_tool.gd (mesh_identity.gd's
## occurrence_ref_for()/subshape_ref_for_hit()) but looser validation:
## unlike a Mate, a Measure entity can be the currently-open Part's own
## root content (occurrence_id == "" - MeasureEntityRefSchema's own
## docstring), and both picks can land on the very same Occurrence or root
## content - measuring across two features of one part (a hole's spacing,
## a wall's thickness) is the common case, not the "two different parts"
## requirement Mates has. The only restriction: both picks must belong to
## the same loaded root Part, since compute_measurement (measure.py's own
## `measure()`) resolves each ref's occurrence_id as a top-level Occurrence
## of the one Part named in the URL - there is nothing to compare across
## two unrelated assemblies anyway, and this client only ever has one
## loaded at a time.

const BackendSession := preload("res://scripts/backend_session.gd") ## the API key and this app's own X-Document-Session on every call
signal picks_changed()
signal result_changed()

const API_PREFIX := "/document"
const MeshIdentity := preload("res://scripts/mesh_identity.gd")
const OriginPick := preload("res://scripts/origin_pick.gd")

var active := false ## wrist tablet's "Measure tool" toggle
var backend_url := ""
var api_key := ""

var result: Dictionary = {} ## last MeasurementResultSchema response, or {} (no result / cleared / failed)
var local_only := false ## P4: an observer's own view (live session): no backend, so a measurement is the straight line between the two spots the laser touched, worked out here
var mm_per_world_metre: Callable = func() -> float: return 1000.0 ## local_only: millimetres of the model per metre of the world (the model may be scaled; main.gd session_world_to_mm)

var _picks: Array[Dictionary] = []
var _status := ""
var _busy := false
var _owner_part_id := ""
var _measure_token := 0 ## bumped on every clear/re-measure so a slow, now-superseded request can't overwrite a newer one's result once it eventually completes - see _run_measure()'s own comment


func configure_backend(url: String, key: String) -> void:
	backend_url = url
	api_key = key


func is_busy() -> bool:
	return _busy


func set_active(on: bool) -> void:
	active = on
	if not on:
		clear_picks()


func clear_picks() -> void:
	_picks.clear()
	result = {}
	_status = ""
	_owner_part_id = ""
	_measure_token += 1 # invalidate any request still in flight from before this clear
	picks_changed.emit()
	result_changed.emit()


func status_text() -> String:
	if _status != "":
		return _status
	match _picks.size():
		0:
			return "Pick a vertex, edge or face to measure."
		1:
			return "Pick a second entity to compare, or view this measurement alone."
		_:
			return ""
	return ""


func picked_entities() -> Array:
	## [{part, kind, body_id, index, face_index, key}] for face_highlight.gd, in pick order (a face, edge or vertex).
	var out := []
	for p in _picks:
		if p.has("origin_item"):
			continue # (an Origin item is no face, edge or corner: world_origin.gd lights it)
		var entity: Dictionary = (p.get("entity", {}) as Dictionary).duplicate()
		entity["part"] = p.get("part")
		if not entity.has("face_index"):
			entity["face_index"] = p.get("face_index", -1)
		out.append(entity)
	return out


func picked_points() -> Array:
	## World positions of where each pick landed (in pick order), for the in-world dimension (measure_dimensions.gd).
	## A pick whose part has left the tree, or that came without a hit point, is skipped.
	var out := []
	for p in _picks:
		var part = p.get("part")
		var local: Vector3 = p.get("hit_local", Vector3.INF)
		if part != null and is_instance_valid(part) and part.is_inside_tree() and local.is_finite():
			out.append((part as Node3D).to_global(local))
	return out


func picked_labels() -> Array:
	var out := []
	for p in _picks:
		out.append(p["label"])
	return out


func try_pick(part: Node3D, face_index: int, entity: Dictionary = {}, hit_point: Vector3 = Vector3.INF) -> void:
	## Called by controller.gd's trigger handler while the tool is active.
	## Always sets status and emits picks_changed, even on rejection, so the
	## wrist tablet can show *why* a pick didn't count (mirrors mates_tool.
	## gd's own try_pick). A third pick starts a fresh measurement rather
	## than being ignored (mates_tool.gd's own cap-at-2 behaviour) - Measure
	## is meant for picking through several things in a row, not one
	## deliberate creation step.
	##
	## Deliberately does NOT bail out while _busy (a real, in-flight request
	## from a previous pick) - a quick real second pick right after the
	## first would otherwise be silently dropped waiting on a network round
	## trip that hasn't returned yet (found by an e2e run against a real
	## backend, not assumed: the two-entity case never even fired). Instead
	## _run_measure()'s own _measure_token guards against the *stale*
	## request's result landing after this newer one has already started.
	if not active:
		return
	if _picks.size() >= 2:
		clear_picks()
	if local_only:
		_try_pick_local(part, face_index, hit_point)
		return
	var occ_ref := MeshIdentity.occurrence_ref_for(part)
	var subshape := MeshIdentity.subshape_ref_for_hit(part, face_index)
	var kind := "face"
	if not subshape.is_empty() and not entity.is_empty() and str(entity.get("kind", "face")) != "face":
		# The laser was on an edge or vertex of that face (topology_pick.gd): measure that instead of the face.
		kind = str(entity["kind"])
		subshape = {"body_id": str(entity["body_id"]), "shape_type": kind, "index": int(entity["index"])}
	var rejection := _validate_pick(occ_ref, subshape)
	if rejection != "":
		_status = rejection
		picks_changed.emit()
		return
	_picks.append({
		"occurrence_id": occ_ref["occurrence_id"],
		"subshape_ref": subshape,
		"label": str(part.name) if kind == "face" else "%s (%s)" % [str(part.name), kind], # Node.name is a StringName, not a String - cast once here (mates_tool.gd's own precedent)
		"part": part, # for face_highlight.gd: the picked face/edge/vertex stays lit
		"face_index": face_index,
		"entity": entity if kind != "face" else {},
		"hit_local": part.to_local(hit_point) if hit_point.is_finite() and part.is_inside_tree() else Vector3.INF, # where the laser landed, in the part's own space: measure_dimensions.gd hangs the in-world dimension off it and it follows the part
	})
	_owner_part_id = occ_ref["owner_part_id"]
	_status = ""
	picks_changed.emit()
	await _run_measure()


func try_pick_origin(part: Node3D, item: String, hit_point: Vector3 = Vector3.INF, root_part_id: String = "") -> void:
	## O5b (docs/origin-scope.md sections 7 and 10, D5): an Origin point or axis of a placed component (`part`), or of the assembly itself (`part` null: occurrence "", the root Part
	## `root_part_id`) is measured with `origin_item` where a face, edge or corner is measured with `subshape_ref` (DIDSA-CAD O3a: the Origin is analytic - an axis is an infinite
	## line, a plane an infinite plane - and against a picked face, edge or corner the picked side stays finite). A third pick starts afresh, as try_pick does.
	if part == null:
		await pick_origin_item(root_part_id, "", item, "Assembly origin", null, hit_point)
		return
	var occ_ref := MeshIdentity.occurrence_ref_for(part)
	if occ_ref.is_empty():
		if active and not local_only:
			_status = "This part has no backend identity yet (not loaded from the backend)."
			picks_changed.emit()
		return
	await pick_origin_item(str(occ_ref["owner_part_id"]), str(occ_ref["occurrence_id"]), item, str(part.name), part, hit_point)


func pick_origin_item(owner_id: String, occurrence_id: String, item: String, label: String, part: Node3D = null, hit_point: Vector3 = Vector3.INF) -> bool:
	## The same pick by occurrence id: a tree row's Origin item (occurrence_tree_view.gd) comes in here. True when it counted.
	if not active or local_only or OriginPick.measure_item(item) == "":
		return false
	if _picks.size() >= 2:
		clear_picks()
	if owner_id == "":
		_status = "No assembly is loaded to measure."
		picks_changed.emit()
		return false
	if not _picks.is_empty() and owner_id != _owner_part_id:
		_status = "Both entities must belong to the same loaded assembly."
		picks_changed.emit()
		return false
	_picks.append({
		"occurrence_id": occurrence_id,
		"origin_item": item,
		"label": "%s (%s)" % [label, str(OriginPick.LABELS.get(item, item)).to_lower()],
		"part": part,
		"face_index": -1,
		"entity": {},
		"hit_local": part.to_local(hit_point) if part != null and hit_point.is_finite() and part.is_inside_tree() else Vector3.INF,
	})
	_owner_part_id = owner_id
	_status = ""
	picks_changed.emit()
	await _run_measure()
	return true


func picked_origins() -> Array:
	## [{part, occurrence_id, item}] for the Origin picks (world_origin.gd keeps them drawn and lit; `part` is null for the assembly's own).
	var out := []
	for p in _picks:
		if p.has("origin_item"):
			out.append({"part": p.get("part"), "occurrence_id": str(p["occurrence_id"]), "item": str(p["origin_item"])})
	return out


func _try_pick_local(part: Node3D, face_index: int, hit_point: Vector3) -> void:
	## P4, an observer's own view: the pick is where the laser touched. No identity is needed (there is no server to name a face to), only the spot; the second pick gives the
	## straight-line distance and the offset along each world axis, in millimetres of the model. Nothing is sent anywhere.
	if not hit_point.is_finite() or not is_instance_valid(part) or not part.is_inside_tree():
		_status = "Point at the model and pull the trigger."
		picks_changed.emit()
		return
	_picks.append({"part": part, "face_index": face_index, "entity": {}, "label": str(part.name), "hit_local": part.to_local(hit_point)})
	_status = ""
	picks_changed.emit()
	_run_measure_local()


func _run_measure_local() -> void:
	var points := picked_points()
	if points.size() < 2:
		result = {}
		result_changed.emit()
		return
	var a: Vector3 = points[0]
	var b: Vector3 = points[1]
	var k := float(mm_per_world_metre.call())
	var delta := (b - a) * k
	result = {"distance": delta.length(), "delta": [delta.x, delta.y, delta.z], "local": true}
	result_changed.emit()


func _validate_pick(occ_ref: Dictionary, subshape: Dictionary) -> String:
	## Pure, no network - "" means OK, else a user-facing rejection reason.
	## Deliberately does NOT reject root content (occurrence_id == "") or a
	## repeat of the first pick's own occurrence - both are valid Measure
	## targets, unlike Mates (see this script's own docstring).
	if occ_ref.is_empty():
		return "This part has no backend identity yet (not loaded from the backend)."
	if subshape.is_empty():
		return "This part has no face identity yet (not loaded from the backend)."
	if not _picks.is_empty() and occ_ref["owner_part_id"] != _owner_part_id:
		return "Both entities must belong to the same loaded assembly."
	return ""


static func entity_ref(pick: Dictionary) -> Dictionary:
	## Pure - one MeasureEntityRef: {occurrence_id, subshape_ref}, or {occurrence_id, origin_item} for an Origin pick (exactly one of the two, the backend's rule).
	if pick.has("origin_item"):
		return {"occurrence_id": pick["occurrence_id"], "origin_item": OriginPick.measure_item(str(pick["origin_item"]))}
	return {"occurrence_id": pick["occurrence_id"], "subshape_ref": pick["subshape_ref"]}


func _run_measure() -> void:
	## A fresh token per call: if a *later* pick (and so a later call to this
	## same function) completes and bumps _measure_token before this one's
	## own request comes back, this call's result is stale - a real
	## overlapping-request race (confirmed against a real backend, not
	## assumed), not just a theoretical one - so it's discarded rather than
	## clobbering the newer, still-in-flight or already-applied result.
	## Whichever call's token is still current when it returns is the one
	## that gets to clear _busy and apply its own result.
	_measure_token += 1
	var my_token := _measure_token
	_busy = true
	var refs := []
	for p in _picks:
		refs.append(entity_ref(p))
	var api_result := await _api_request(HTTPClient.METHOD_POST, "/parts/%s/measure" % _owner_part_id, {"refs": refs})
	if my_token != _measure_token:
		return # superseded by a later pick/clear while this request was in flight
	_busy = false
	if api_result["ok"]:
		result = api_result["json"] if api_result["json"] != null else {}
		_status = ""
	else:
		result = {}
		_status = "Couldn't measure: %s" % api_result["error"]
	result_changed.emit()


func _api_request(method: int, path: String, body_dict) -> Dictionary:
	## Same fresh-HTTPRequest-per-call pattern as mates_tool.gd/appearance_tool.
	## gd's own _api_request - see either's docstring.
	var req := HTTPRequest.new()
	add_child(req)
	var headers := BackendSession.headers(api_key, true)
	var body := "" if body_dict == null else JSON.stringify(body_dict)
	var err := req.request(backend_url + API_PREFIX + path, headers, method, body)
	if err != OK:
		req.queue_free()
		return {"ok": false, "code": 0, "json": null, "error": "request failed to start (error %d)" % err}
	var result_arr: Array = await req.request_completed
	req.queue_free()
	var result_code: int = result_arr[0]
	var response_code: int = result_arr[1]
	var raw: PackedByteArray = result_arr[3]
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "code": response_code, "json": null, "error": "network error (result %d)" % result_code}
	var parsed = JSON.parse_string(raw.get_string_from_utf8()) if raw.size() > 0 else null
	var ok: bool = response_code >= 200 and response_code < 300
	return {"ok": ok, "code": response_code, "json": parsed, "error": ("" if ok else str(parsed))}
