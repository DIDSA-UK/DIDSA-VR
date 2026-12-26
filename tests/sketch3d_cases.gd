extends SceneTree
## Headless, no network: the drawing rules of the 3D sketch (scripts/design_table/sketch3d/proposal.gd) against DIDSA-CAD's docs/3d-sketch-cases.json, the worked
## cases its own rules are held to. The json is COPIED to tests/fixtures/3d_sketch_cases.json; with a DIDSA-CAD checkout reachable (env DIDSA_CAD_DIR, else
## ../DIDSA-CAD) the test also fails if the copy differs. Every case: the words, the end (within 0.01 mm, as the file says), the point it ends on, the relations and
## sizes in their order, what it says it will keep, the line it lies over and the point off the plane. Then, as the app's test does: a server takes the steps and
## finds nothing in them that was so already, and moving the aim by a twentieth of a reach changes nothing.
## Run: "$GODOT" --headless --path . --script res://tests/sketch3d_cases.gd

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Kept := preload("res://scripts/design_table/sketch3d/kept.gd")
const Rules := preload("res://scripts/design_table/sketch3d/proposal.gd")
const FakeSketch := preload("res://tests/helpers/fake_sketch3d.gd")
const FIXTURE := "res://tests/fixtures/3d_sketch_cases.json"


func _check(ok: bool, label: String, why := "") -> void:
	if not ok and why != "":
		print("  | ", label, ": ", why)
	print("SMOKE ", label, ": ", ok)


func _source_check(text: String) -> String:
	var dir := OS.get_environment("DIDSA_CAD_DIR")
	var candidates: Array[String] = []
	if dir != "":
		candidates.append(dir.path_join("docs/3d-sketch-cases.json"))
	candidates.append(ProjectSettings.globalize_path("res://").path_join("../DIDSA-CAD/docs/3d-sketch-cases.json"))
	for p in candidates:
		if FileAccess.file_exists(p):
			return "same" if FileAccess.get_file_as_string(p) == text else "DIFFERENT (%s)" % p
	return "no source"


static func aim_of(a: Dictionary, right := 0.0, up := 0.0) -> Aim:
	# Moved by a share of the reach where the sketch is, about 5000 mm away.
	var by: float = a["reach_at_0"] + a["reach_per_mm"] * 5000.0
	var from := G.along(G.along(G.from(a["origin"]), G.from(a["right"]), right * by), G.from(a["up"]), up * by)
	return Aim.ray(from, a["direction"], a["right"], a["up"], a["reach_at_0"], a["reach_per_mm"])


static func part_of(p: Variant) -> Targets.Part:
	var part := Targets.Part.new()
	if p != null:
		for list in [["corners", "corner"], ["middles", "middle"], ["centres", "centre"]]:
			for c in p[list[0]]:
				part.add_point(list[1], c["at"], c["ref"])
		for e in p["edges"]:
			part.add_edge(e["a"], e["b"], e["ref"])
		for f in p["faces"]:
			part.add_face(f["at"], f["normal"], f["ref"], f["outline"])
	return part


static func mode_of(c: Dictionary) -> Rules.Mode:
	var m: Dictionary = c["mode"]
	var mode := Rules.Mode.new()
	if m["plane"] is Dictionary:
		mode.plane = SketchPlane.picked(m["plane"]["at"], m["plane"]["normal"], m["plane"]["ref"])
	elif m["plane"] != null:
		mode.plane = SketchPlane.named({"front": "XY", "right": "YZ", "top": "XZ"}[m["plane"]])
	mode.lock = -1 if m["lock"] == null else G.AXIS_KEYS.find(m["lock"])
	mode.snap = m["snap"]
	mode.infer = m["infer"]
	mode.other = m["other"]
	for key in c.get("typed", {}):
		if c["typed"][key] != null:
			mode.set(key, c["typed"][key])
	return mode


static func from_of(f: Variant, state: State) -> Rules.From:
	if f == null:
		return null
	if f.get("base") == null:
		return Rules.From.point(f["start"], state.place_of(f["start"]))
	var holds := []
	for k in G.AXIS_KEYS:
		var h: Variant = f["holds"][k]
		holds.append(null if h == null else Kept.hold(h["point"], h["offset"], h["offset"] != 0.0))
	return Rules.From.walk(f["start"], G.from(f["base"]), holds)


static func plain(all: Array, without: Array) -> Array:
	## The relations or sizes without some fields, to compare with the file's.
	return all.map(func(one: Dictionary) -> Dictionary:
		var out := one.duplicate()
		for key in without:
			out.erase(key)
		return out)


static func difference(want: Dictionary, got: RefCounted) -> String:
	## "" or how what the rules say differs from what the case expects.
	if want.get("nothing", false):
		return "" if got == null else "not nothing: " + got.words
	if want.has("cannot"):
		return "" if got is Rules.Cannot and got.words == want["cannot"] else "not that it cannot: %s" % ("nothing" if got == null else got.words)
	if not got is Rules.Proposal:
		return "nothing" if got == null else got.words
	var p: Rules.Proposal = got
	if p.words != want["words"]:
		return "words: " + p.words
	if G.dist(p.end, G.from(want["end"])) >= 0.01:
		return "end: %s" % p.end
	if p.end_id != ("" if want["end_id"] == null else want["end_id"]):
		return "end id: " + p.end_id
	if plain(p.relations, ["id", "inferred"]) != want["relations"] or not p.relations.all(func(r: Dictionary) -> bool: return r["inferred"]):
		return "relations: %s" % [p.relations]
	if plain(p.sizes, ["id", "label", "part"]) != want["sizes"]:
		return "sizes: %s" % [p.sizes]
	if p.keeps_words() != want["keeps"]:
		return "keeps: " + p.keeps_words()
	if p.over_line != ("" if want.get("over_line") == null else want["over_line"]):
		return "over line: " + p.over_line
	if (p.off_point == null) != (want.get("off_point") == null) or p.off_point != null and G.dist(p.off_point, G.from(want["off_point"])) >= 0.01:
		return "off point: %s" % [p.off_point]
	return ""


func _initialize() -> void:
	var text := FileAccess.get_file_as_string(FIXTURE)
	var source := _source_check(text)
	print("SMOKE the fixture is DIDSA-CAD's docs/3d-sketch-cases.json (same, or no source to compare): ", not source.begins_with("DIFFERENT"), " (", source, ")")
	var file: Dictionary = JSON.parse_string(text)
	var cases: Array = file["cases"]
	_check(cases.size() >= 75, "there are at least 75 cases")
	var right := 0
	var taken := 0
	var steady := 0
	for c in cases:
		var state := State.from_json(file["sketches"][c["sketch"]])
		var from := from_of(c.get("from"), state)
		var part := part_of(c.get("part"))
		var run := func(r := 0.0, u := 0.0) -> RefCounted:
			return Rules.propose(state, aim_of(c["aim"], r, u), from, mode_of(c), part, c.get("through", ""))
		var got: RefCounted = run.call()
		var off := difference(c["expect"], got)
		right += int(off == "")
		if off != "":
			_check(false, "case '%s'" % c["name"], off)
			continue

		if got is Rules.Proposal:
			var server := FakeSketch.new(state)
			server.know_part(c.get("part"), c["mode"]["plane"])
			var n := [0]
			var refused: Dictionary = server.edit(got.steps("" if from == null else from.start_id, func() -> String:
				n[0] += 1
				return "new%d" % n[0]))
			off = JSON.stringify(refused) if refused.has("type") else ("" if server.dropped.is_empty() else "already so: %s" % [server.dropped])
		taken += int(off == "")
		if off != "":
			_check(false, "case '%s': a server takes it" % c["name"], off)

		# A flat face is hit exactly where the aim goes.
		var loose: bool = c["expect"].get("words") == "start on a flat face"
		off = ""
		for by in [[0.05, 0.0], [-0.05, 0.0], [0.0, 0.05], [0.0, -0.05]]:
			var b: RefCounted = run.call(by[0], by[1])
			if (b == null) != (got == null) or got != null and b.words != got.words:
				off = "words: %s" % ("" if b == null else b.words)
			elif got is Rules.Proposal and (b.relations != got.relations or b.sizes != got.sizes or not loose and G.dist(b.end, got.end) >= 0.01):
				off = "end, relations or sizes"
		steady += int(off == "")
		if off != "":
			_check(false, "case '%s': not near the edge of a reach" % c["name"], off)
	_check(right == cases.size(), "all %d cases are right" % cases.size(), str(right))
	_check(taken == right, "a server takes every one, and nothing in it was so already", str(taken))
	_check(steady == right, "no case hangs on a twentieth of a reach", str(steady))
	quit()
