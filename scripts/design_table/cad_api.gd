extends Node
## The design table's line to the DIDSA-CAD backend: ONE request in flight at a time, in the order they were asked.
##
## The backend holds a single in-memory Document per session and its sketch calls build on each other
## (a point must exist before the line that uses it), and main.gd's own loads already learned that
## overlapping calls can 500 or interleave. So every call takes a ticket and waits its turn; two
## coroutines (a tap and a dimension, say) can never reorder or overlap.
##
## Paths are the full route ("/document/parts/..." or "/sketch/sketches/..."); sketch routes live under
## /sketch, not /document, so unlike mates_tool.gd's helper nothing is prefixed here. Every call carries the app's own
## X-Document-Session (backend_session.gd), so VR's document is separate from the flat app's on a shared backend.
##
## request() returns {ok, code, json, error}; fetch_bytes() returns {ok, code, bytes, error}. Both are
## coroutines. Tests give the sketch logic a fake Callable with the same shape instead of this node.

const BackendSession := preload("res://scripts/backend_session.gd") ## the API key and this app's own X-Document-Session
const DocumentRevision := preload("res://scripts/session/document_revision.gd") ## P2: the backend's X-Document-Revision on every answer, kept for a hosting session's doc_changed on every call
signal _turn

var backend_url := ""
var api_key := ""
var requests_sent := 0

var _next_ticket := 0
var _serving := 0


func configure(url: String, key: String) -> void:
	backend_url = url
	api_key = key
	_insert_ok = -1 # (another backend may answer differently)
	_api_features = null


func is_configured() -> bool:
	return not backend_url.is_empty() and not api_key.is_empty()


var insert_before_provider := Callable() ## D9 (spec 13, D3): () -> the first rolled-back feature's id, or "" when nothing is rolled back (the table's build tree sets it)
var _api_features = null ## Array once /health has been read, else null


func load_api_features() -> void:
	## Reads /health's `api_features` once; a failed question is asked again next time.
	if _api_features != null:
		return
	var r: Dictionary = await request(HTTPClient.METHOD_GET, "/health", null)
	if not r["ok"] or not (r["json"] is Dictionary):
		return
	var feats = r["json"].get("api_features")
	_api_features = feats if feats is Array else (feats.keys() if feats is Dictionary else [])


func has_api_feature(feature: String) -> bool:
	return _api_features is Array and (_api_features as Array).has(feature)


var _insert_ok := -1 ## -1 = not asked yet, 0 = the backend's /health does not list feature.insert_before, 1 = it does


static func creates_feature(method: int, path: String) -> bool:
	## The calls spec 13 says take `insert_before`: every POST .../<kind>-features, its .../coarse-preview, .../features/sketch, ai-plan/validate, and the single feature DELETE
	## (a client that previews by making and deleting sends it there too). The two gear job routes (.../jobs) refuse it, so they are not matched.
	var p := path.split("?")[0]
	if not p.begins_with("/document/parts/"):
		return false
	var rest := p.trim_prefix("/document/parts/")
	var slash := rest.find("/")
	if slash < 0:
		return false
	var tail := rest.substr(slash + 1)
	if method == HTTPClient.METHOD_POST:
		return tail.ends_with("-features") or tail.ends_with("-features/coarse-preview") or tail == "features/sketch" or tail == "ai-plan/validate"
	if method == HTTPClient.METHOD_DELETE:
		return tail.begins_with("features/") and tail.count("/") == 1 # (not .../cascade)
	return false


func supports_insert_before() -> bool:
	## Does this backend's /health list `feature.insert_before` in `api_features` (DIDSA-CAD tree overhaul D3)? Asked once and remembered; an older one ignores the parameter and appends.
	## If the question itself can't be answered (no network) the answer is "no" and is not remembered.
	if _insert_ok >= 0:
		return _insert_ok == 1
	var r: Dictionary = await request(HTTPClient.METHOD_GET, "/health", null)
	return _note_insert_before(r)


func _insert_before_supported() -> bool:
	## The same answer asked from inside a turn of `request` (it must not queue behind itself, so it sends directly).
	if _insert_ok >= 0:
		return _insert_ok == 1
	return _note_insert_before(await _send(HTTPClient.METHOD_GET, "/health", null))


func _note_insert_before(r: Dictionary) -> bool:
	if not r["ok"] or not (r["json"] is Dictionary):
		return false
	var feats = r["json"].get("api_features")
	var listed: bool = (feats is Array and (feats as Array).has("feature.insert_before")) or (feats is Dictionary and (feats as Dictionary).has("feature.insert_before"))
	_insert_ok = 1 if listed else 0
	return listed


static func with_insert_before(path: String, feature_id: String) -> String:
	return path + ("&" if path.contains("?") else "?") + "insert_before=" + feature_id.uri_encode()


func request(method: int, path: String, body_dict = null) -> Dictionary:
	var ticket := _next_ticket
	_next_ticket += 1
	while _serving != ticket:
		await _turn
	if insert_before_provider.is_valid() and creates_feature(method, path) and not path.contains("insert_before="):
		var at := str(insert_before_provider.call())
		if at != "" and await _insert_before_supported():
			path = with_insert_before(path, at) # (rolled back: the new feature goes in at the bar, spec 13; asked inside this call's turn so the order of calls holds)
	var result := await _send(method, path, body_dict)
	_serving += 1
	_turn.emit()
	return result


var _view_filters := -1 ## -1 = not asked yet, 0 = the backend lacks the Build tree's glb parameters, 1 = it has them


func supports_view_filters() -> bool:
	## Does this backend's assembly-mesh.glb take hidden_feature_ids and rollback_excluded_feature_ids (DIDSA-CAD 2026-10-03)? Asked once
	## from its OpenAPI document and remembered. An older backend ignores them silently, so Hide / Show and Roll back would claim to
	## work and change nothing. If the question itself can't be answered (no network) the answer is "yes" and is not remembered.
	if _view_filters >= 0:
		return _view_filters == 1
	var r: Dictionary = await request(HTTPClient.METHOD_GET, "/openapi.json", null)
	if not r["ok"] or not (r["json"] is Dictionary):
		return true
	_view_filters = 1 if view_filters_in(r["json"]) else 0
	return _view_filters == 1


static func view_filters_in(openapi: Dictionary) -> bool:
	## True if the OpenAPI document's assembly-mesh.glb GET lists both parameters.
	var paths: Dictionary = openapi.get("paths", {})
	for route in paths:
		if str(route).ends_with("/assembly-mesh.glb"):
			var names: Array = []
			for param in (paths[route] as Dictionary).get("get", {}).get("parameters", []):
				names.append(str((param as Dictionary).get("name", "")))
			return names.has("hidden_feature_ids") and names.has("rollback_excluded_feature_ids")
	return false


func fetch_bytes(path: String) -> Dictionary:
	var ticket := _next_ticket
	_next_ticket += 1
	while _serving != ticket:
		await _turn
	var result := await _send(HTTPClient.METHOD_GET, path, null, true)
	_serving += 1
	_turn.emit()
	return result


func request_read(method: int, path: String, body_dict, reader: Callable) -> Dictionary:
	## As `request`, for an answer too large to read between two frames (the meshes of a frame's members): `reader.call(json)` works in another thread, and what it
	## gives is the `json` of the answer.
	var ticket := _next_ticket
	_next_ticket += 1
	while _serving != ticket:
		await _turn
	var result := await _send(method, path, body_dict, true)
	_serving += 1
	_turn.emit()
	var bytes: PackedByteArray = result["bytes"]
	var got := [null]
	var ok: bool = result["ok"]
	var task := WorkerThreadPool.add_task(func() -> void:
		var json: Variant = JSON.parse_string(bytes.get_string_from_utf8()) if not bytes.is_empty() else null
		got[0] = reader.call(json) if ok and json != null else json)
	while not WorkerThreadPool.is_task_completed(task):
		await get_tree().process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	result["json"] = got[0]
	if not ok and not bytes.is_empty():
		result["error"] = error_text(got[0])
	result["bytes"] = PackedByteArray()
	return result


func _send(method: int, path: String, body_dict, want_bytes: bool = false) -> Dictionary:
	if not is_configured():
		return {"ok": false, "code": 0, "json": null, "bytes": PackedByteArray(), "error": "no backend configured"}
	requests_sent += 1
	var req := HTTPRequest.new()
	add_child(req)
	var headers := BackendSession.headers(api_key, true)
	var body: String = "" if body_dict == null else (body_dict if body_dict is String else JSON.stringify(body_dict)) # a String is sent as it is: a native file's own text keeps its integers (re-serialising would turn 0 into 0.0)
	var err := req.request(backend_url + path, headers, method, body)
	if err != OK:
		req.queue_free()
		return {"ok": false, "code": 0, "json": null, "bytes": PackedByteArray(), "error": "request failed to start (error %d)" % err}
	var result: Array = await req.request_completed
	req.queue_free()
	var result_code: int = result[0]
	var response_code: int = result[1]
	var raw: PackedByteArray = result[3]
	DocumentRevision.note(result[2])
	if result_code != HTTPRequest.RESULT_SUCCESS:
		return {"ok": false, "code": response_code, "json": null, "bytes": PackedByteArray(), "error": "network error (result %d)" % result_code}
	var ok: bool = response_code >= 200 and response_code < 300
	if want_bytes:
		return {"ok": ok, "code": response_code, "json": null, "bytes": raw, "error": "" if ok else raw.get_string_from_utf8().left(300)}
	var parsed = JSON.parse_string(raw.get_string_from_utf8()) if raw.size() > 0 else null
	return {"ok": ok, "code": response_code, "json": parsed, "text": raw.get_string_from_utf8(), "bytes": PackedByteArray(), "error": "" if ok else error_text(parsed)} # `text`: the answer as it came (a snapshot sent back with PUT .../state must keep its integers, which `json` does not)


static func error_text(parsed) -> String:
	## The backend's own `detail`, as plain text a status line can show.
	if parsed is Dictionary and parsed.has("detail"):
		var detail = parsed["detail"]
		if detail is Dictionary:
			if str(detail.get("type", "")) == "text_unsupported_characters":
				return str(detail.get("message", "This font has no such characters.")) # the backend names them
			if str(detail.get("type", "")) in ["invalid_guide_curve_ref", "invalid_spring_parameters", "spring_failed"] and detail.has("detail"):
				return str(detail["detail"]) # the backend's words: a loft guide names the guide and the section, a spring says why (e.g. its solid length)
			var named := str(detail.get("type", detail.get("message", JSON.stringify(detail))))
			for why in ["reason", "with"]: # (which way a thin wall or an end failed)
				if detail.has(why):
					named += " (%s)" % str(detail[why])
			if named == "missing_reference" and detail.has("entity_type") and detail.has("feature_id"): # (a line or a point of a 3D sketch; a 2D one has a `sketch_id`)
				named += " (%s)" % str(detail["entity_type"])
			if named == "reference_not_upstream" and detail.has("field"): # (an Extrude's end or its direction)
				named += " (%s)" % str(detail["field"])
			return named
		if detail is Array and not detail.is_empty() and detail[0] is Dictionary:
			return str(detail[0].get("msg", JSON.stringify(detail[0])))
		return str(detail)
	return str(parsed) if parsed != null else "unknown error"
