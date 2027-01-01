extends RefCounted
## The members of one frame with their lines and their sections: what its joints are called and which are alike goes by them. DIDSA-CAD's
## `client/lib/fabrication/joint_words.dart` in GDScript, over an answer of the server as it came. Nothing here changes the answer.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameLines := preload("res://scripts/design_table/fabrication/frame_lines.gd")
const MOST_TRIES := 20000 ## at a hub of many equal members there are too many ways to try them all

var answer: Dictionary
var state: FrameState
var _in_view: FrameLines
var _pieces := {} ## line that is a member -> the pieces it is in


func _init(of: Dictionary, in_view: FrameLines = null) -> void:
	answer = of
	state = FrameState.new(of["state"])
	_in_view = in_view
	for m in of["members"]:
		for id in m["line_ids"]:
			_pieces.get_or_add(id, []).append(m)


static func vec(v: Array) -> Vector3:
	return Vector3(v[0], v[1], v[2])


static func way_words(way: Vector3) -> String:
	## Which way a line runs. The part is Y up.
	var w := way.normalized()
	const ONE_DEGREE := 0.99985
	if absf(w.y) > ONE_DEGREE:
		return "Upright"
	if absf(w.x) > ONE_DEGREE:
		return "Level, along X"
	if absf(w.z) > ONE_DEGREE:
		return "Level, along Z"
	return "Level" if absf(w.y) < 0.01745 else "Sloping"


func pieces_of(member: String) -> Array:
	## The pieces that a line is in: two or more when others cut it.
	return _pieces.get(member, [])


func line_ids_of(member: String) -> Array:
	## The lines of the piece that a line is in, itself among them.
	return _pieces[member][0]["line_ids"] if _pieces.has(member) else [member]


func has_member(member: String) -> bool:
	return _pieces.has(member)


func segment_of(member: String) -> Array:
	## [a, b] of a member's line, in mm. For one that is not in view the ends of its piece have to do; [] when there is none.
	var line: Dictionary = _in_view.of_member(member) if _in_view != null else {}
	if not line.is_empty():
		return [line["a"], line["b"]]
	var pieces := pieces_of(member)
	return [] if pieces.is_empty() else [vec(pieces[0]["start"]), vec(pieces[-1]["end"])]


func section_of(member: String) -> Dictionary:
	var pieces := pieces_of(member)
	return {} if pieces.is_empty() else state.section_by_key(pieces[0]["section"]).get("section", {})


static func members_of(joint: Dictionary) -> Array:
	var out := []
	for e in joint["ends"]:
		var id := FrameState.member_of_end(e)
		if not out.has(id):
			out.append(id)
	return out


func _way_from(end: String) -> Vector3:
	## Which way the member of an end runs from the joint; for one that goes on past it, from its a to its b. ZERO when that is not known.
	var line := segment_of(FrameState.member_of_end(end))
	if line.is_empty():
		return Vector3.ZERO
	var way: Vector3 = (line[1] - line[0]).normalized()
	return -way if end.ends_with(":b") else way


func in_line(joint: Dictionary) -> bool:
	## The two members of a joint go on in one line.
	var ends: Array = joint["ends"]
	if ends.size() != 2 or ends.any(func(e: String) -> bool: return e.ends_with(":on")):
		return false
	return _way_from(ends[0]).dot(_way_from(ends[1])) < -cos(deg_to_rad(5.0))


func member_words(member: String) -> String:
	## "SHS 50x50x3, upright".
	var words := []
	if section_of(member).has("name"):
		words.append(section_of(member)["name"])
	var line := segment_of(member)
	if not line.is_empty():
		words.append(way_words(line[1] - line[0]).to_lower())
	return ", ".join(words)


func _runs_in(joint: Dictionary, ends: Array) -> String:
	## "along X runs in": what is said of the others where only `ends` are mitred; "" when they are all of the joint.
	var others: Array = joint["ends"].filter(func(e: String) -> bool: return not ends.has(e))
	if ends.is_empty() or others.is_empty():
		return ""
	var way := func(member: String) -> String:
		var line := segment_of(member)
		if line.is_empty():
			return ""
		var words := way_words(line[1] - line[0])
		return words.get_slice(", ", 1) if words.contains(", ") else words.to_lower()
	var its: String = way.call(FrameState.member_of_end(others[0]))
	if others.size() == 1 and its != "" and members_of(joint).filter(func(m: String) -> bool: return way.call(m) == its).size() == 1:
		return "%s runs in" % its
	return "the other runs in" if others.size() == 1 else "the others run in"


func kind_words(joint: Dictionary, kind: String, order: Variant = null, ends: Array = []) -> String:
	## What a way to make a joint is called there. `order` and `ends`: of the option it is for.
	match kind:
		"mitre":
			var others := _runs_in(joint, ends)
			if others != "":
				return "Mitre, %s" % others
			return "Butt" if in_line(joint) else "Mitre"
		"bend":
			return "Bent"
		"flat", "cope", "open":
			return kind.capitalize()
		"through":
			var members := members_of(joint)
			if not order is Array or order.is_empty() or members.size() != 2:
				return "One runs through"
			var first := str(order[0])
			var other: String = members[1] if members[0] == first else members[0]
			var a := segment_of(first)
			var b := segment_of(other)
			if not a.is_empty() and not b.is_empty():
				var way := way_words(a[1] - a[0])
				if (way == "Upright") != (way_words(b[1] - b[0]) == "Upright"):
					return "%s runs through" % way.get_slice(",", 0)
			var its_name := str(section_of(first).get("name", ""))
			if its_name != "" and its_name != str(section_of(other).get("name", "")):
				return "%s runs through" % its_name
			return "This runs through" if first == members[0] else "The other runs through"
	return kind


# --- Joints that are alike -----------------------------------------------------------------

func like(joint: Dictionary) -> Array:
	## Every other joint like this one, as {joint, ends}: `ends` says whose end takes the place of each of its ends. Alike: the same sections, as many ends, of the same
	## sort, and the same angles between them to a degree.
	var out := []
	for other in answer["joints"]:
		if not same_ends(other["ends"], joint["ends"]):
			var ends := _match(joint["ends"], other["ends"])
			if not ends.is_empty():
				out.append({"joint": other, "ends": ends})
	return out


static func same_ends(a: Array, b: Array) -> bool:
	return a.size() == b.size() and a.all(b.has)


## One search for the ends of `there` in the places of those of `here`.
class _Match:
	var here: Array
	var there: Array
	var a: Array
	var b: Array
	var sections_a: Array
	var sections_b: Array
	var best := []
	var best_score := [INF, INF, 1]
	var taken := []
	var tries := 0

	static func _angle(p: Vector3, q: Vector3, goes_on: bool) -> float:
		var angle := acos(clampf(p.dot(q), -1.0, 1.0))
		return minf(angle, PI - angle) if goes_on else angle # (of a member that goes on there is no saying which way it runs)

	static func _on(end: String) -> bool:
		return end.ends_with(":on")

	func place(i: int) -> void:
		if i == here.size():
			_score()
			return
		for j in there.size():
			if tries >= MOST_TRIES:
				return
			if taken.has(j) or _on(here[i]) != _on(there[j]) or not FrameState.same_json(sections_a[i], sections_b[j]):
				continue
			var fits := true
			for k in i:
				tries += 1
				var goes_on := _on(here[i]) or _on(here[k])
				if absf(_angle(a[i], a[k], goes_on) - _angle(b[j], b[taken[k]], goes_on)) > deg_to_rad(1.0):
					fits = false
					break
			if fits:
				taken.append(j)
				place(i + 1)
				taken.pop_back()

	func _score() -> void:
		## There may be many ways, all as good for the angles: then the uprights go together, then those that run the same way in the room (either way along it), then
		## the ones that lie the same way round. Rounded, so that what the numbers of a sketch are out by does not decide.
		var upright := 0.0
		var room := 0.0
		for i in here.size():
			var p: Vector3 = a[i].abs()
			var q: Vector3 = b[taken[i]].abs()
			upright += absf(p.y - q.y)
			room += absf(p.x - q.x) + absf(p.z - q.z)
		var turned := 0
		if here.size() >= 3:
			turned = 1 if a[0].cross(a[1]).dot(a[2]) * b[taken[0]].cross(b[taken[1]]).dot(b[taken[2]]) < -1e-6 else 0
		var found := [roundf(upright * 50.0), 0.0 if room < 0.04 * here.size() else 1.0, turned]
		if found < best_score:
			best = taken.duplicate()
			best_score = found


func _match(here: Array, there: Array) -> Dictionary:
	if here.size() != there.size():
		return {}
	var m := _Match.new()
	m.here = here
	m.there = there
	m.a = here.map(_way_from)
	m.b = there.map(_way_from)
	if m.a.has(Vector3.ZERO) or m.b.has(Vector3.ZERO):
		return {}
	m.sections_a = here.map(func(e: String) -> Dictionary: return section_of(FrameState.member_of_end(e)))
	m.sections_b = there.map(func(e: String) -> Dictionary: return section_of(FrameState.member_of_end(e)))
	m.place(0)
	var out := {}
	for i in m.best.size():
		out[here[i]] = there[m.best[i]]
	return out


static func apply(to: FrameState, joint: Dictionary, choice: Dictionary, also: Array) -> FrameState:
	## `to` with `joint` made as `choice` says, and each of `also` (from `like`) made like it.
	var next := to.with_joint(choice, joint["ends"])
	for one in also:
		var members := {}
		for e in one["ends"]:
			members[FrameState.member_of_end(e)] = FrameState.member_of_end(one["ends"][e])
		var its := choice.duplicate()
		its["ends"] = choice["ends"].map(func(e: String) -> String: return one["ends"].get(e, e))
		if choice.get("order") is Array:
			its["order"] = choice["order"].map(func(id: String) -> String: return members.get(id, id))
		next = next.with_joint(its, one["joint"]["ends"])
	return next


# --- A bent piece ----------------------------------------------------------------------------

func along_piece(member: String) -> Dictionary:
	## The lines of the piece that a line is in -> whether each runs the other way along it than that line does. What is chosen for one of them must be chosen for all,
	## or they are no longer one piece.
	var lines := line_ids_of(member)
	var against := {member: false}
	var corners := []
	for j in answer["joints"]:
		if lines.size() > 1 and j["kind"] == "bend":
			var ends: Array = j["ends"].filter(func(e: String) -> bool: return lines.has(FrameState.member_of_end(e)))
			if ends.size() == 2:
				corners.append(ends)
	var grown := true
	while grown:
		grown = false
		for ends in corners:
			for pair in [[ends[0], ends[1]], [ends[1], ends[0]]]:
				var from := FrameState.member_of_end(pair[0])
				var to := FrameState.member_of_end(pair[1])
				if against.has(from) and not against.has(to):
					# End to start they run the same way; two ends or two starts, against each other.
					against[to] = against[from] != (pair[0].right(1) == pair[1].right(1))
					grown = true
	for id in lines:
		against.get_or_add(id, false)
	return against


func joint_at(ends: Array) -> Dictionary:
	for j in answer["joints"]:
		if same_ends(j["ends"], ends):
			return j
	return {}


func lost_sources() -> Dictionary:
	## Source id -> why its line is gone.
	var out := {}
	var sources := state.sources()
	for path in answer.get("lost_references", []):
		var i := str(path).get_slice("[", 1).to_int() if str(path).begins_with("state.sources[") else -1
		if i >= 0 and i < sources.size():
			out[str(sources[i]["id"])] = str(answer.get("reference_reasons", {}).get(path, ""))
	return out


static func lost_words(reason: String) -> String:
	return {"sketch_missing": "The sketch of a line is gone", "sketch_has_no_place": "The plane of its sketch is gone", "construction": "A line is a construction line now",
			"edge_lost": "The edge of a member is gone", "not_straight": "The edge of a member is no longer straight",
			"no_length": "A line has no length any more"}.get(reason, "The line of a member is gone")


func warnings_at(ends: Array) -> Array:
	## What there is to say about a joint, each once.
	var out := []
	for w in answer.get("warnings", []):
		if w.get("ends", []).any(ends.has) and not out.has(w["message"]):
			out.append(w["message"])
	return out


func notes() -> Array:
	## What there is to say about the frame but not about its lost lines: equal words once, with how many there are.
	var count := {}
	for w in answer.get("warnings", []):
		if w["code"] != "line_lost":
			count[w["message"]] = count.get(w["message"], 0) + 1
	return count.keys().map(func(m: String) -> String: return m if count[m] == 1 else "%d ×: %s" % [count[m], m])


func mass(pieces: Array) -> Variant:
	## In kg; null when a piece has no material.
	var sum := 0.0
	for m in pieces:
		if m.get("mass_kg") == null:
			return null
		sum += m["mass_kg"]
	return sum
