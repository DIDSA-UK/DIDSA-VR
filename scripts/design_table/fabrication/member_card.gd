extends RefCounted
## What the panel says and does about the members in focus. DIDSA-CAD's `client/lib/fabrication/member_card.dart` without its widgets. A bent piece is one: what is
## chosen for it is chosen for all its lines.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")
const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const Run := preload("res://scripts/design_table/fabrication/frame_run.gd")
const HANDED := ["angle", "channel", "own"] ## the shapes a mirror image of which is another

var run: Run
var layout: FrameLayout
var sections: Sections
var ids: Array ## the lines, the first one taken first


func _init(of_run: Run, with: FrameLayout, catalogue: Sections, of: Array) -> void:
	run = of_run
	layout = with
	sections = catalogue
	ids = of


func pieces() -> Array:
	## Each piece once, by the line of it that was taken first.
	var seen := []
	var firsts := []
	for id in ids:
		if not seen.has(id):
			seen.append_array(layout.line_ids_of(id))
			firsts.append(id)
	return firsts


func line_ids() -> Array:
	var out := []
	for p in pieces():
		out.append_array(layout.line_ids_of(p))
	return out


func body_ids() -> Array:
	var out := []
	for p in pieces():
		for m in layout.pieces_of(p):
			out.append(m["body_id"])
	return out


func _source_of(id: String) -> Variant:
	## null for the other lines of a bent piece: that has the source of the line it is named after.
	for m in layout.pieces_of(id):
		if m["id"] == id:
			return m["source_id"]
	return null


func section_of(id: String) -> Dictionary:
	## The section it is to have, as a choice; {} when that is not known.
	var key: Variant = run.state.choice_of(id).get("section")
	if key == null:
		var source: Variant = _source_of(id)
		for s in run.state.sources():
			if source != null and str(s["id"]) == str(source):
				key = s["section"]
	if key == null and not layout.pieces_of(id).is_empty():
		key = layout.pieces_of(id)[0]["section"]
	return FrameState.choice_of_section(run.state.section_by_key(key))


func one_section() -> bool:
	var first := section_of(ids[0])
	return ids.all(func(id: String) -> bool: return FrameState.same_json(section_of(id).get("section"), first.get("section")))


func choice() -> Dictionary:
	return run.state.choice_of(ids[0])


# --- Changing them ----------------------------------------------------------------------------

func _change(change: Callable, step: Variant = null) -> void:
	## `change.call(what is chosen for a line, whether it runs against the first of its piece, what is chosen for that one)` gives what becomes something else.
	var next := run.state
	for first in pieces():
		var along := layout.along_piece(first)
		var chosen := next.choice_of(first)
		next = next.with_members(along.keys(), func(id: String, was: Dictionary) -> Dictionary: return change.call(was, along[id], chosen))
	run.change(next, step)


func turn_by(degrees: float) -> void:
	_change(func(was: Dictionary, against: bool, _first: Dictionary) -> Dictionary: return {"turn": round_turn(FrameState.turn_of(was) + (-degrees if against else degrees))})


func turn_to(degrees: float) -> void:
	_change(func(was: Dictionary, against: bool, first: Dictionary) -> Dictionary:
		var by := degrees - FrameState.turn_of(first)
		return {"turn": round_turn(FrameState.turn_of(was) + (-by if against else by))}, "turn")


static func round_turn(degrees: float) -> float:
	## Between -180 (not itself) and 180.
	var t := fposmod(degrees, 360.0)
	return t - 360.0 if t > 180.0 else t


func mirror(on: bool) -> void:
	_change(func(was: Dictionary, _against: bool, first: Dictionary) -> Dictionary: return {} if FrameState.mirrored(first) == on else {"mirror": not FrameState.mirrored(was)})


func place(anchor: Variant, shift: Vector2) -> void:
	## Where the line runs in the section: `shift` in the section's own axes, from the anchor.
	_place_each(func(_first: Dictionary) -> Array: return [anchor, shift])


func shift_to(axis: int, mm: float) -> void:
	## Each member keeps its own anchor, and its shift the other way.
	_place_each(func(first: Dictionary) -> Array:
		var shift := FrameState.shift_of(first)
		shift[axis] = mm
		return [FrameState.anchor_of(first), shift], "shift-x" if axis == Vector2.AXIS_X else "shift-y")


func _place_each(place_of: Callable, step: Variant = null) -> void:
	## `place_of.call(what is chosen for the first line of a piece)` gives its anchor and its shift.
	_change(func(was: Dictionary, against: bool, first: Dictionary) -> Dictionary:
		var to: Array = place_of.call(first)
		var anchor: Variant = to[0]
		var shift: Vector2 = to[1]
		# Seen along the piece, left and right of a line that runs the other way have changed over, unless its section is mirrored for that.
		if not (against and FrameState.mirrored(was) == FrameState.mirrored(first)):
			return {"anchor": anchor, "shift": [shift.x, shift.y]}
		return {"anchor": anchor + [2, 0, -2][(anchor - 1) % 3] if anchor is int else anchor, "shift": [-shift.x if shift.x != 0.0 else 0.0, shift.y]}, step)


func _next_sizes(by: int) -> Dictionary:
	var out := {}
	for first in pieces():
		var next := sections.next_size(section_of(first), by) if sections != null else {}
		if not next.is_empty():
			for id in layout.line_ids_of(first):
				out[id] = next
	return out


func size(by: int) -> void:
	## The next size up (1) or down (-1) in its family.
	var next := _next_sizes(by)
	if not next.is_empty():
		run.change(run.state.with_member_sections(next, _source_of))


func set_section(to: Dictionary) -> void:
	var all := {}
	for id in line_ids():
		all[id] = to
	run.change(run.state.with_member_sections(all, _source_of))


# --- The panel ---------------------------------------------------------------------------------

func title() -> String:
	var n := pieces().size()
	return "Member" if n == 1 else "%d members" % n


func about() -> String:
	var its := pieces()
	var built := []
	for p in its:
		built.append_array(layout.pieces_of(p))
	var words := []
	if its.size() == 1:
		if not built.is_empty():
			words.append(" + ".join(built.map(func(m: Dictionary) -> String: return "%.0f" % m["length_mm"])) + " mm")
		if layout.line_ids_of(its[0]).size() > 1:
			words.append("one bent piece")
		else:
			var line := layout.segment_of(its[0])
			if not line.is_empty():
				words.append(FrameLayout.way_words(line[1] - line[0]).to_lower())
	var mass: Variant = layout.mass(built)
	if mass != null:
		words.append("%.1f kg" % mass)
	return "  ·  ".join(words)


func joints() -> Array:
	## [ends, what to call it] of each joint of the one member.
	var its := pieces()
	if its.size() != 1:
		return []
	var lines := layout.line_ids_of(its[0])
	var out := []
	for j in layout.answer["joints"]:
		var mine: Array = j["ends"].filter(func(e: String) -> bool: return lines.has(FrameState.member_of_end(e)))
		if not mine.is_empty():
			out.append([j["ends"], "Joint" if lines.size() > 1 else {"a": "Start joint", "b": "End joint"}.get(mine[0].get_slice(":", 1), "Joint on the way")])
	return out


func rows() -> Array:
	var open := not run.closing
	var now := choice()
	var section := section_of(ids[0])
	var out := [
		{"id": "size:-1", "text": "Size down", "group": "Section", "disabled": not open or _next_sizes(-1).is_empty()},
		{"id": "size:1", "text": "Size up", "group": "Section", "disabled": not open or _next_sizes(1).is_empty()},
		{"id": "member_section", "text": "Section: %s" % (section.get("section", {}).get("name", "...") if one_section() else "several"), "wide": true, "group": "Section", "disabled": not open},
		{"id": "turn:90", "text": "Turn left 90°", "group": "Turn", "disabled": not open},
		{"id": "turn:-90", "text": "Turn right 90°", "group": "Turn", "disabled": not open},
		{"id": "member_turn", "text": "Turn: %s°" % Sections.mm_text(FrameState.turn_of(now)), "group": "Turn", "disabled": not open},
	]
	if ids.any(func(id: String) -> bool: return HANDED.has(section_of(id).get("section", {}).get("shape"))):
		out.append({"id": "member_mirror", "text": "Mirrored", "toggle": true, "held": true, "group": "Turn", "pressed": FrameState.mirrored(now), "disabled": not open})
	var shift := FrameState.shift_of(now)
	out.append_array([
		{"id": "member_place", "text": "Put the line on a point of the section", "wide": true, "group": "Where its line runs", "disabled": not open},
		{"id": "member_centroid", "text": "Centroid", "group": "Where its line runs", "disabled": not open or FrameState.anchor_of(now) is String and FrameState.anchor_of(now) == "centroid"},
		{"id": "member_across", "text": "Across: %s" % Sections.mm_text(shift.x), "group": "Where its line runs", "disabled": not open},
		{"id": "member_up", "text": "Up: %s" % Sections.mm_text(shift.y), "group": "Where its line runs", "disabled": not open},
	])
	for j in joints():
		out.append({"id": "go_joint:%s" % ",".join(j[0]), "text": j[1], "group": "Its joints", "disabled": not open})
	out.append({"id": "member_out", "text": "Take out", "wide": true, "group": "Its joints" if not joints().is_empty() else "This member", "disabled": not open})
	return out
