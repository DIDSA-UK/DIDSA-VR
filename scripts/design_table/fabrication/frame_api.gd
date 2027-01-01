extends RefCounted
## The calls about frames and their sections, over the table's own line to the server (cad_api.gd). Every call answers {ok, value, words, refused, unsure}: `words` why it
## failed, for the user; `refused` the server's reason (its `detail`) when it will not have it, so that nothing was saved; `unsure` when no answer came, so that it may
## have been done all the same. As DIDSA-CAD's `client/lib/api/fabrication_api.dart`.

const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const BodyMesh := preload("res://scripts/design_table/fabrication/body_mesh.gd")
const TYPE := "fabrication"
const ROUTE := "fabrication-features"
const REFUSALS := {
	"invalid_section": "That section can not be made",
	"invalid_joint": "The server refused it",
	"invalid_state": "The server refused it",
	"not_a_straight_line": "A member needs a straight line",
	"depends_on_this_feature": "The frame can not use something that is built from it",
	"no_lines": "A frame needs a line",
	"line_missing": "That line is not in the part at this point of its history",
	"fabrication_failed": "The server could not make a member there",
	"cut_list_failed": "The part can not be built, so there is no cut list",
}
const IN_ITS_OWN_WORDS := ["invalid_section", "invalid_joint", "invalid_state"]

var cad: Object ## cad_api.gd, or a test's fake with its `request`
var _sections: Sections = null
var _sections_from := ""


func _init(over: Object) -> void:
	cad = over


static func words_for(detail: Dictionary) -> String:
	if IN_ITS_OWN_WORDS.has(detail.get("type")) and detail.get("reason") is String:
		return detail["reason"]
	return REFUSALS.get(detail.get("type"), "The server refused it")


static func read_answer(r: Dictionary) -> Dictionary:
	## An answer of cad_api.request as this file gives it.
	if r["ok"]:
		return {"ok": r["json"] != null, "value": r["json"], "words": "" if r["json"] != null else "The server's answer could not be read", "refused": {}, "unsure": r["json"] == null, "code": r["code"]}
	var detail: Variant = r["json"].get("detail") if r.get("json") is Dictionary else null
	var refused: bool = int(r["code"]) == 422 and detail is Dictionary and REFUSALS.has(detail.get("type"))
	var words := words_for(detail) if refused else ("The server can not be reached" if int(r["code"]) == 0 else "Server returned %d: %s" % [int(r["code"]), r["error"]])
	return {"ok": false, "value": null, "words": words, "refused": detail if refused else {}, "unsure": not refused, "code": int(r["code"])}


func _ask(method: int, path: String, body: Variant = null) -> Dictionary:
	return read_answer(await cad.request(method, path, body))


func _ask_and_read(path: String, body: Dictionary, reader: Callable) -> Dictionary:
	## For the answers with meshes in them.
	if cad.has_method("request_read"):
		return read_answer(await cad.request_read(HTTPClient.METHOD_POST, path, body, reader))
	var r := await _ask(HTTPClient.METHOD_POST, path, body)
	if r["ok"]:
		r["value"] = reader.call(r["value"])
	return r


static func _path(part_id: String, rest: String) -> String:
	return "/document/parts/%s/%s" % [part_id, rest]


func create(part_id: String, state: Dictionary, insert_before := "") -> Dictionary:
	## `insert_before`: the feature it goes before, if not at the end.
	return await _ask(HTTPClient.METHOD_POST, _path(part_id, "fabrication-features") + ("" if insert_before == "" else "?insert_before=" + insert_before.uri_encode()), {"state": state})


func read(part_id: String, feature_id: String) -> Dictionary:
	return await _ask(HTTPClient.METHOD_GET, _path(part_id, "fabrication-features/%s" % feature_id))


func put_state(part_id: String, feature_id: String, state: Dictionary) -> Dictionary:
	## The whole frame in the place of the one that is there: how it is changed, and how Undo and Cancel work. Without the numbers of the cut list, which cost a build of
	## all that comes after the frame at every change.
	return await _ask(HTTPClient.METHOD_PUT, _path(part_id, "fabrication-features/%s/state" % feature_id), {"state": state, "numbered": false})


func joint_options(part_id: String, feature_id: String, ends: Array) -> Dictionary:
	## The ways to make the corner where `ends` meet, each with a `mesh` for each of its `bodies` as body_mesh.gd reads one. None when they do not meet any more.
	return await _ask_and_read(_path(part_id, "fabrication-features/%s/joint-options" % feature_id), {"ends": ends}, BodyMesh.of_options)


func meshes(part_id: String, known: Array, rolled_back: Array, quality: float) -> Dictionary:
	## Every body of the part, those of `known` mesh keys without their mesh (body_mesh.gd). `rolled_back`: the features it is to be built without.
	return await _ask_and_read(_path(part_id, "mesh"), {"known": known, "rollback_excluded_feature_ids": rolled_back, "quality": quality}, BodyMesh.of_bodies)


func cut_list(part_id: String, buying: Dictionary) -> Dictionary:
	## Over every frame of the part.
	return await _ask(HTTPClient.METHOD_POST, _path(part_id, "cut-list"), buying)


func outline(shape: String, dims: Dictionary) -> Dictionary:
	return await _ask(HTTPClient.METHOD_POST, "/document/sections/outline", {"shape": shape, "dims": dims})


func sections() -> Dictionary:
	## `value` is a Sections. They do not change while a server runs, so they are asked for once.
	var from := str(cad.get("backend_url"))
	if _sections == null or _sections_from != from:
		var r := await _ask(HTTPClient.METHOD_GET, "/document/sections")
		if not r["ok"]:
			return r
		_sections = Sections.new(r["value"])
		_sections_from = from
	return {"ok": true, "value": _sections, "words": "", "refused": {}, "unsure": false, "code": 200}


func find_made(part_id: String, source_ids: Array) -> Dictionary:
	## The frame of the part that has any of these sources: one whose making was never answered. `value` null when there is none.
	var r := await _ask(HTTPClient.METHOD_GET, _path(part_id, "features"))
	if not r["ok"]:
		return r
	var rows: Variant = r["value"]
	r["value"] = null
	for f in rows if rows is Array else rows.get("features", []):
		if f.get("type") == TYPE and f.get("state") is Dictionary and f["state"]["sources"].any(func(s: Dictionary) -> bool: return source_ids.has(str(s["id"]))):
			r["value"] = f
	return r


func feature_ids(part_id: String) -> Variant:
	## The ids of all features the part has, or null when that got no answer.
	var r := await _ask(HTTPClient.METHOD_GET, _path(part_id, "features"))
	if not r["ok"]:
		return null
	var rows: Array = r["value"] if r["value"] is Array else r["value"].get("features", [])
	return rows.map(func(f: Dictionary) -> String: return str(f.get("id", "")))


func delete(part_id: String, feature_id: String) -> Dictionary:
	## The frame, with what is built on it.
	return await _ask(HTTPClient.METHOD_DELETE, _path(part_id, "features/%s/cascade" % feature_id))


func goes_with(part_id: String, feature_id: String) -> Dictionary:
	## `value`: the ids of the features that go when the frame does.
	return await _ask(HTTPClient.METHOD_GET, _path(part_id, "features/%s/cascade-preview" % feature_id))
