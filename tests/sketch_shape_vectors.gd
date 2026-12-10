extends SceneTree
## Headless, no network: the shape proposals (scripts/motion/shape_proposals.gd, parity follow-ups F8, written from DIDSA-CAD's docs/motion/sketch-projector-spec.md
## section 13) against DIDSA-CAD's docs/motion/sketch-shape-vectors.json (34 cases, 73 frames; the file's shapes come from the flat app's test fake). The json is COPIED to
## tests/fixtures/sketch_shape_vectors.json; with a DIDSA-CAD checkout reachable (env DIDSA_CAD_DIR, else ../DIDSA-CAD) the test also fails if the copy differs.
## Replay (spec 13.7): P = input.points with the earlier frames' expected.result laid over it; the proposal is computed from P, the grabbed id and the frame's target and
## compared with expected.proposal (same ids, each coordinate within the case's tolerance); plain or hybrid is decided from the constraints and equals expected.hybrid; the
## provisional sizes computed equal the file's; a hybrid frame makes 13.4's call with the file's sizes and its written-back points equal expected.result; a refused case
## (the grab rule's part that needs no rigidity) has no frames.
## Run: "$GODOT" --headless --path . --script res://tests/sketch_shape_vectors.gd

const Shapes := preload("res://scripts/motion/shape_proposals.gd")
const FIXTURE := "res://tests/fixtures/sketch_shape_vectors.json"

var failures := 0


func _check(ok: bool, label: String) -> void:
	print("SMOKE ", label, ": ", ok)
	if not ok:
		failures += 1


func _source_check(text: String) -> String:
	var dir := OS.get_environment("DIDSA_CAD_DIR")
	var candidates: Array[String] = []
	if dir != "":
		candidates.append(dir.path_join("docs/motion/sketch-shape-vectors.json"))
	candidates.append(ProjectSettings.globalize_path("res://").path_join("../DIDSA-CAD/docs/motion/sketch-shape-vectors.json"))
	for p in candidates:
		if FileAccess.file_exists(p):
			return "same" if FileAccess.get_file_as_string(p) == text else "DIFFERENT (%s)" % p
	return "no source"


static func _lay(base: Dictionary, over: Dictionary) -> Dictionary:
	var out := base.duplicate(true)
	for id in over:
		out[id] = over[id]
	return out


## "" or why the positions differ (the same ids; each coordinate within tol).
static func same_points(got: Variant, want: Dictionary, tol: float) -> String:
	if not (got is Dictionary):
		return "no answer"
	var gk := (got as Dictionary).keys()
	var wk := want.keys()
	gk.sort()
	wk.sort()
	if gk != wk:
		return "ids %s, expected %s" % [gk, wk]
	for id in wk:
		for c in 2:
			if not (absf(float(got[id][c]) - float(want[id][c])) <= tol):
				return "%s[%d] %.10f vs %.10f (tol %.3g)" % [id, c, float(got[id][c]), float(want[id][c]), tol]
	return ""


func _initialize() -> void:
	var text := FileAccess.get_file_as_string(FIXTURE)
	var doc: Variant = JSON.parse_string(text)
	if not (doc is Dictionary):
		_check(false, "fixture parses")
		quit(1)
		return
	_check(true, "fixture copy vs DIDSA-CAD: %s" % _source_check(text))
	var cases: Array = doc["cases"]
	var n_frames := 0
	var passed := 0
	var hybrid_frames := 0
	var by_kind := {}
	for c: Dictionary in cases:
		var inp: Dictionary = c["input"]
		var records: Dictionary = inp["shapes"]
		var exists := {}
		for lid in inp["lines"]:
			exists[lid] = true
		for sid in records:
			if str(records[sid].get("kind", "")) == "arc":
				exists[sid] = true
		var tol: float = float(c["tolerance"])
		var shape := Shapes.locate(records, inp["points"], exists, str(inp["grabbed"]))
		var refusal := "not a shape point" if shape.is_empty() else Shapes.grab_refusal(shape, inp["constraints"], records)
		var grab_ok := refusal == ""
		var problem := ""
		if grab_ok != bool(c["grab"]):
			problem = "grab %s (%s), the file says %s" % [grab_ok, refusal, c["grab"]]
		var P: Dictionary = (inp["points"] as Dictionary).duplicate(true)
		if problem == "" and grab_ok:
			var k := 0
			for f: Dictionary in c["frames"]:
				k += 1
				n_frames += 1
				var want: Dictionary = f["expected"]
				var T: Array = f["target"]
				var hybrid := Shapes.is_hybrid(shape, inp["constraints"], records)
				if hybrid != bool(want["hybrid"]):
					problem = "frame %d: hybrid %s, the file says %s" % [k, hybrid, want["hybrid"]]
					break
				var got: Dictionary = Shapes.frame(shape, str(inp["grabbed"]), P, T, inp["constraints"], inp["lines"], inp["pinned"], records, hybrid, want["provisional"])
				var why := same_points(got["proposal"], want["proposal"], tol) if want["proposal"] != null else ("" if got["proposal"] == null else "a proposal, the file has none")
				if why != "":
					problem = "frame %d proposal: %s" % [k, why]
					break
				if hybrid:
					hybrid_frames += 1
					var mine := Shapes.provisional_for(shape, inp["constraints"], P, got["proposal"])
					why = same_points(_pairs(mine), _pairs(want["provisional"]), tol)
					if why != "":
						problem = "frame %d provisional sizes: %s" % [k, why]
						break
					if str(got["clamp"]) != str(want["clamp"]):
						problem = "frame %d clamp %s, the file says %s" % [k, got["clamp"], want["clamp"]]
						break
				why = same_points(got["result"], want["result"], tol)
				if why != "":
					problem = "frame %d result: %s" % [k, why]
					break
				P = _lay(P, want["result"]) # the file's numbers, so errors do not accumulate
		if problem == "":
			passed += 1
		var kind := str(c["id"]).split("-")[0]
		if not by_kind.has(kind):
			by_kind[kind] = [0, 0]
		by_kind[kind][0] += 1
		by_kind[kind][1] += 1 if problem == "" else 0
		_check(problem == "", "shape case %s%s" % [c["id"], "" if problem == "" else " (" + problem + ")"])
	_check(passed == cases.size(), "shape vectors: %d cases, %d frames (%d hybrid), %d passed; per family %s" % [cases.size(), n_frames, hybrid_frames, passed, by_kind])
	_slot_chords(cases)
	print("SMOKE ", "PASSED" if failures == 0 else "FAILED")
	quit(0 if failures == 0 else 1)


## DIDSA-CAD's DOF plan part 4d: a slot's record names two construction chords (a to b, c to d). They are its own lines: the slot is
## intact only while both exist. A slot from a backend older than 4d names none and stays intact without them.
func _slot_chords(cases: Array) -> void:
	var inp: Dictionary = {}
	for c: Dictionary in cases:
		if str(c["id"]) == "slot-corner":
			inp = c["input"]
	var records: Dictionary = inp.get("shapes", {})
	var sid := ""
	for id in records:
		if str(records[id].get("kind", "")) == "slot":
			sid = str(id)
	if sid == "":
		_check(false, "slot chords: the slot-corner case has a slot")
		return
	var rec: Dictionary = records[sid]
	var exists := {}
	for lid in inp["lines"]:
		exists[lid] = true
	for k in ["arc1_id", "arc2_id"]:
		exists[str(rec[k])] = true
	var chords := [str(rec.get("chord1_id", "")), str(rec.get("chord2_id", ""))]
	var whole := Shapes.intact("slot", rec, inp["points"], exists)
	var without_chord := exists.duplicate()
	without_chord.erase(chords[1])
	var older: Dictionary = rec.duplicate()
	older.erase("chord1_id")
	older.erase("chord2_id")
	var older_exists := exists.duplicate()
	older_exists.erase(chords[0])
	older_exists.erase(chords[1])
	_check(chords[0] != "" and chords[1] != "" and exists.has(chords[0]) and exists.has(chords[1]), "slot chords: the slot names two chords and both are among the case's lines")
	_check(whole and not Shapes.intact("slot", rec, inp["points"], without_chord), "slot chords: intact with both chords, not once one is gone")
	_check(Shapes.intact("slot", older, inp["points"], older_exists), "slot chords: a slot with no chords (a backend before 4d) is intact without them")
	# A user constraint on a chord makes a corner drag hybrid; a slot without chords has the old touch set.
	var corner := {"kind": "slot", "rec": rec, "role": Shapes.role_in("slot", rec, str(rec["a_point_id"]))}
	var older_corner := {"kind": "slot", "rec": older, "role": corner["role"]}
	var touch: Dictionary = Shapes.touch_set(corner, records)
	var older_touch: Dictionary = Shapes.touch_set(older_corner, records)
	_check(touch["lines"].has(chords[0]) and touch["lines"].has(chords[1]) and not older_touch["lines"].has(chords[0]) and not older_touch["lines"].has(""), "slot chords: both chords are in a corner's touch set, and a slot without them has the old set")
	var on_chord := [{"id": "user-horizontal", "type": "horizontal", "line_id": chords[0]}]
	var with_ids: Dictionary = rec.duplicate()
	with_ids["structural_constraint_ids"] = []
	_check(Shapes.is_hybrid({"kind": "slot", "rec": with_ids, "role": corner["role"]}, on_chord, records), "slot chords: a user Horizontal on a chord makes the corner drag hybrid")
	# A Length on a chord (a-b) is the slot's width: the radius is half of it, and the corners refuse a grab.
	var width := [{"id": "user-width", "type": "distance", "point_a_id": str(rec["a_point_id"]), "point_b_id": str(rec["b_point_id"]), "distance": 20.0}]
	var radius: Variant = Shapes.size_of(corner, "radius", width, records)
	_check(radius != null and absf(float(radius) - 10.0) < 1e-9 and Shapes.grab_refusal(corner, width, records) != "", "slot chords: a Length on a chord is the width (radius 10 from 20) and the corners refuse a grab")


## A {id: value} dictionary as {id: [value, 0]}, so same_points compares the sizes.
static func _pairs(sizes: Dictionary) -> Dictionary:
	var out := {}
	for id in sizes:
		out[id] = [float(sizes[id]), 0.0]
	return out
