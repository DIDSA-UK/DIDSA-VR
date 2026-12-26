extends SceneTree
## Talks to a real backend, same caveat as the other e2e_*.gd tests (LOCAL ONLY — never against a shared backend): a 3D sketch by its rules and its session alone
## (scripts/design_table/sketch3d/), no scene. A portal is drawn by laser without waiting for answers, pulled to a frame, its span and height changed, a line deleted,
## and all of it undone to the empty sketch; then by the tip of a controller on a plane 250 off XY. What is shown is what the server has after every step, and
## nothing the rules kept was refused or known already. Also a refusal with its words, Box frame, Split, Mirror and Bend, opening again, Save and Cancel.
## Run: DIDSA_NO_LANDING=1 "$GODOT" --headless --path . --script res://tests/e2e_sketch3d.gd
## Needs secrets.cfg to point at a running backend (tools/start_backend.sh).

const CadApi := preload("res://scripts/design_table/cad_api.gd")
const NewDocument := preload("res://scripts/design_table/new_document.gd")
const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Drawing := preload("res://scripts/design_table/sketch3d/drawing.gd")
const Session := preload("res://scripts/design_table/sketch3d/session.gd")
const Hand := preload("res://tests/helpers/sketch3d_hand.gd") ## only to know where to point
const X := [1, 0, 0]
const Y := [0, 1, 0]
const AWAY := [0, 0, -1]

var _api: CadApi
var _part := ""
var _s: Session
var _hand: Hand


func _check(ok: bool, label: String, why: Variant = "") -> void:
	if not ok:
		print("  | ", label, ": ", why, " | says: ", _s.look().says if _s != null else "", " | notice: ", _s.notice() if _s != null else "")
	print("SMOKE ", label, ": ", ok)


func _initialize() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg — this test needs a running local backend, see tests/README.md")
		quit()
		return
	_api = CadApi.new()
	root.add_child(_api)
	await process_frame
	_api.configure(str(cfg.get_value("backend", "url")), str(cfg.get_value("backend", "api_key")))
	await _api.load_api_features()
	_check(_api.has_api_feature("sketch_3d"), "the backend lists sketch_3d")
	var made := await NewDocument.new(Callable(_api, "request")).start_assembly()
	_part = made["root_id"]
	_check(made["ok"], "a new document", made["error"])
	await _portal()
	await _on_a_plane()
	await _tools()
	quit()


func _use(got: Dictionary, tip := false) -> void:
	_check(got["session"] != null, "a sketch is open", got["words"])
	_s = got["session"]
	_hand = Hand.new(null, tip)
	_hand.drawing = _s.drawing


func _towards(way: Array, digits := "") -> void:
	_hand.towards(way)
	_s.aim_at(_hand.aim)
	for k in digits:
		_s.key(k)


func _at(p: Variant) -> void:
	_s.aim_at(_hand.aim_to(p))


func _lines() -> Array:
	return Hand.lines_of(_s.drawing.state)


func _is_there(label: String, want: Variant = null) -> void:
	## Everything is answered, nothing went wrong, and the server has what is shown (and what was wanted).
	await _s.settled()
	var there: Dictionary = await _api.request(HTTPClient.METHOD_GET, Session.path(_part, _s.feature_id))
	var same: bool = there["ok"] and _alike(State.from_json(there["json"]["state"]).to_json(), _s.drawing.state.to_json())
	var right: bool = want == null or _lines() == Hand.pieces(want)
	var told: bool = _s.answer.get("dropped", []) == [] and _s.answer.get("solved", false) and _s.warnings().is_empty()
	_check(same and right and told and _s.notice() == "" and _s.drawing.waiting() == 0, label, [same, right, told, _s.answer.get("dropped"), _lines()])


static func _alike(a: Variant, b: Variant) -> bool:
	return JSON.stringify(a, "", true) == JSON.stringify(b, "", true)


func _portal() -> void:
	_use(await Session.create(_api, _part, false))
	var empty := _s.drawing.state.to_json()
	# Each at once, without waiting for the answer to the one before.
	_towards(Y, "400")
	_s.trigger()
	_towards(X, "600")
	_s.trigger()
	_at([600, 6, 0])
	_check(_s.look().says == "Pull the trigger: line along Y, level with a point", "what the third line will be")
	_check(_s.look().keeps == "Will keep: along Y, level with the point", "and what it will keep", _s.look().keeps)
	_s.trigger()
	_check(_s.drawing.waiting() == 3 and _s.drawing.state.lines.size() == 3, "three lines are shown before any answer")
	var frame := [[[0, 0, 0], [0, 400, 0]], [[0, 400, 0], [600, 400, 0]], [[600, 400, 0], [600, 0, 0]]]
	_s.finish_run()
	await _is_there("the portal", frame)
	_check(int(_s.answer["freedoms"]) == 0, "nothing of it is free", _s.answer["freedoms"])
	var portal := _s.drawing.state.to_json()

	_s.start_tool(Drawing.Tool.PULL)
	_towards(AWAY, "500")
	_check(_s.look().says == "Pull the trigger: pull 3 lines along Z" and _s.look().keeps == "Will make 5 lines", "what the pull will do")
	var guess := Hand.pieces(_s.look().preview.lines)
	_s.trigger()
	var behind := frame.map(func(l: Array) -> Array: return l.map(func(p: Array) -> Array: return [p[0], p[1], -500]))
	var all: Array = frame + behind + [[[0, 400, 0], [0, 400, -500]], [[600, 400, 0], [600, 400, -500]]]
	await _is_there("pulled to a frame", all)
	_check(_lines().filter(func(l: String) -> bool: return not Hand.pieces(frame).has(l)) == guess, "the preview was right")
	_check(_s.drawing.selection.size() == 8, "the copies are selected")

	var size_of := func(value: float) -> String: return _s.drawing.state.sizes.filter(func(z: Dictionary) -> bool: return z["value"] == value)[0]["id"]
	_s.set_selecting(true)
	_s.set_size(size_of.call(600.0), 900)
	_s.set_size(size_of.call(400.0), 450)
	await _is_there("a span and a height changed", all.map(func(l: Array) -> Array: return l.map(func(p: Array) -> Array: return [p[0] * 1.5, p[1] * 1.125, p[2]])))
	_s.set_size(size_of.call(900.0), 0)
	await _s.settled()
	_check(_s.notice() != "" and not _s.refusal.is_empty() and _s.drawing.state.sizes.any(func(z: Dictionary) -> bool: return z["value"] == 900.0), "a size of 0 is refused, in words", _s.notice())

	var gone: Dictionary = _s.drawing.state.line_between(_s.drawing.state.point_at(G.v(900, 450, 0)), _s.drawing.state.point_at(G.v(900, 0, 0)))
	_s.select([gone["id"]])
	_s.delete([gone["id"]])
	await _is_there("a line deleted")
	_check(_s.drawing.state.lines.size() == 7 and _s.drawing.state.place_of(gone["b"]) == null, "and its loose end with it")

	while _s.can_undo():
		_s.undo()
		if _s.drawing.state.lines.size() == 3:
			await _is_there("undone to the portal", frame)
			_check(_alike(portal, _s.drawing.state.to_json()), "exactly as it was")
	await _is_there("undone to the start", [])
	_check(_alike(empty, _s.drawing.state.to_json()), "nothing is left")
	while _s.can_redo():
		_s.redo()
	await _is_there("all of it done again")
	_check(_s.drawing.state.lines.size() == 7, "the frame without a leg")
	_check(await _s.cancel(), "Cancel of a new sketch")
	_check((await _api.request(HTTPClient.METHOD_GET, Session.path(_part, _s.feature_id if _s.feature_id != "" else "gone")))["code"] == 404, "takes it away")
	_s.close()


func _on_a_plane() -> void:
	var plane: Dictionary = await _api.request(HTTPClient.METHOD_POST, "/document/parts/%s/create-plane-features" % _part, {"plane_type": "offset_face", "face_refs": [{"fixed_plane": "XY"}], "offset": 250.0})
	_check(plane["ok"], "a plane 250 off XY", plane["error"])
	_use(await Session.create(_api, _part, true), true)
	_s.set_plane(SketchPlane.picked([0, 0, 250], [0, 0, 1], {"plane_feature_id": plane["json"]["id"]}))
	_at([100, 100, 250])
	_s.trigger()
	_check(absf(_s.drawing.base()[2] - 250.0) < 0.01, "a start on the plane")
	_towards([3, 4, 0], "300")
	_s.key("0")
	_s.adjust(func(d: Drawing) -> void: d.set_field(1))
	for k in "60":
		_s.key(k)
	_s.trigger()
	_towards(X, "500")
	_s.trigger()
	_s.finish_run()
	await _is_there("by the tip of a controller, on the plane")
	var kinds := _s.drawing.state.relations.map(func(r: Dictionary) -> String: return r["kind"])
	_check(kinds.has("in_plane") and _s.drawing.state.lines.size() == 2, "kept on the plane", kinds)
	_check(await _s.save(), "saved")
	var id := _s.feature_id
	var before := _s.drawing.state.to_json()
	_s.close()
	_use(await Session.open(_api, _part, id, true))
	_check(_alike(before, _s.drawing.state.to_json()), "opened again as it was")
	_at(_s.drawing.state.place_of(_s.drawing.state.points[0]["id"]))
	_s.trigger()
	_towards(AWAY, "70")
	_s.trigger()
	await _is_there("one more line")
	_check(await _s.cancel(), "Cancel of one that was there")
	var there: Dictionary = await _api.request(HTTPClient.METHOD_GET, Session.path(_part, id))
	_check(_alike(before, State.from_json(there["json"]["state"]).to_json()), "puts it back")
	_s.close()


func _tools() -> void:
	_use(await Session.create(_api, _part, false))
	_at([0, 0, 0])
	_s.start_tool(Drawing.Tool.BOX)
	for digits in ["1200", "600", "750"]:
		for k in digits:
			_s.key(k)
		_s.trigger()
	await _is_there("a box frame")
	_check(_s.drawing.state.lines.size() == 12, "of 12 lines")
	var state := _s.drawing.state
	var line_at := func(a: Array, b: Array) -> String: return _s.drawing.state.line_between(_s.drawing.state.point_at(G.from(a)), _s.drawing.state.point_at(G.from(b)))["id"]
	_s.select([line_at.call([0, 750, 0], [1200, 750, 0])])
	_s.start_tool(Drawing.Tool.SPLIT)
	for k in "3":
		_s.key(k)
	_s.trigger()
	await _is_there("a line split")
	_check(_s.drawing.selection.map(func(id: String) -> int: return roundi(_s.drawing.state.place_of(id)[0])) == [400, 800], "the new points are selected")
	_s.select([line_at.call([1200, 0, 0], [1200, 750, 0])])
	_s.start_tool(Drawing.Tool.MIRROR)
	_at([400, 750, 0])
	_s.adjust(func(d: Drawing) -> void: d.set_lock(0))
	_check(_s.look().says == "Pull the trigger: mirror along X about an existing point", "what the mirror will do")
	_s.trigger()
	await _is_there("a leg mirrored")
	_check(_s.drawing.state.lines.size() == 13 and _s.drawing.state.point_at(G.v(-400, 0, 0)) != "", "to the other side")
	# Three lines meet in every corner of the box: a bend goes where only two do.
	_at([-400, 0, 0])
	_s.trigger()
	_towards([0, 0, 1], "200")
	_s.trigger()
	_s.finish_run()
	_s.set_selecting(true)
	_s.select([_s.drawing.state.point_at(G.v(-400, 0, 0))])
	_s.start_tool(Drawing.Tool.BEND)
	for k in "50":
		_s.key(k)
	_s.trigger()
	await _is_there("a bend")
	_check(_s.drawing.state.bends.size() == 1 and _s.drawing.state.bends[0]["radius"] == 50.0, "of radius 50", _s.drawing.state.bends)
	_check(state.lines.size() == 12 and await _s.save(), "saved with all of it")
	_s.close()
