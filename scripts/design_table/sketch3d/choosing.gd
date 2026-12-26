extends RefCounted
## Select in an open 3D sketch: what is picked, the size that is being typed, and what the options panel offers for it. The rules are those of DIDSA-CAD's
## client/lib/sketch3d/sketch_3d_session.dart (its Select half); what goes to the server goes by session.gd.
##
## Lines and points add up; a relation or a size is alone. A size opens for typing: digits on the deck's pad, then Set.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const Words := preload("res://scripts/design_table/sketch3d/words.gd")
const Things := preload("res://scripts/design_table/sketch3d/things.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")
const Session := preload("res://scripts/design_table/sketch3d/session.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const PartOffers := preload("res://scripts/design_table/sketch3d/part_offers.gd")
const NO_MORE_THAN := 9 ## digits in a size
const BUSY := "The last change is still being worked out: press Set again in a moment" ## (the app's words)

var session: Session
var sizing := {} ## the size that is open for typing: {size, is_new, digits}; {} when none is
var said := "" ## what this has to say itself, until the user goes on
var to_part: Targets.Caught = null ## what of the part was pulled on, for the point or line that is selected: then it is that they can be put on. It goes with them
var _offers := {} ## option id -> the size or relation it adds


func _init(of: Session) -> void:
	session = of


func _state() -> State:
	return session.drawing.state


func selection() -> Array:
	return session.drawing.selection


func parts() -> Dictionary:
	return Things.parts_of(_state(), selection())


# Picking.

func _is_part_of_sketch(id: String) -> bool:
	return _state().place_of(id) != null or _state().line(id) != null


func choose(id: String) -> void:
	## A pull on a line, a point, a size or a relation; a second one on it lets go of it again.
	said = ""
	var z: Variant = _state().size(id)
	if z != null and Things.about(_state(), selection())["sizes"].any(func(s: Dictionary) -> bool: return s["id"] == id):
		# What it is about stays selected.
		if not sizing.is_empty() and sizing["size"].get("id") == id:
			cancel_size()
		else:
			start_size(z)
		return
	var had := selection().has(id)
	sizing = {}
	if _is_part_of_sketch(id):
		var now := selection().filter(_is_part_of_sketch)
		if had:
			now.erase(id)
		else:
			now.append(id)
		if now.is_empty():
			to_part = null
		session.select(now)
		return
	to_part = null
	if z != null and not had:
		sizing = {"size": z, "is_new": false, "digits": ""}
	session.select([] if had else [id])


func choose_part(to: Targets.Caught) -> void:
	## A pull on something of the part, with something selected.
	said = ""
	sizing = {}
	session.select(selection()) # (what was refused before is over)
	to_part = to


func leave_part() -> void:
	said = ""
	sizing = {}
	to_part = null


func part_changed() -> void:
	## The bodies were read again: what was pulled on may be another thing now. A size to it that is open goes too, for it would no longer know what it takes the place of.
	to_part = null
	if not sizing.is_empty() and sizing["is_new"] and sizing["size"].get("part") is Dictionary:
		sizing = {}


func clear() -> void:
	said = ""
	sizing = {}
	to_part = null
	session.select([])


func has_any() -> bool:
	return not selection().is_empty() or not sizing.is_empty()


func refresh() -> void:
	## The sketch changed: a size that is open goes when what it is about is gone, and follows what it is now.
	if selection().is_empty():
		to_part = null
	if sizing.is_empty():
		return
	var z: Dictionary = sizing["size"]
	if sizing["is_new"]:
		if not (z["points"] + z["lines"]).all(_state().has):
			sizing = {}
			return
		var now := Words.measured(_state(), z)
		if to_part != null and z["kind"] == "to_plane" and _replaced().is_empty(): # (one that takes the place of another keeps that one's value)
			now = PartOffers.distance(_state(), z["points"][0], to_part)
		sizing["size"] = z if is_nan(now) else z.merged({"value": now}, true)
	else:
		var there: Variant = _state().size(z["id"])
		if there == null:
			sizing = {}
		else:
			sizing["size"] = there


# Changing.

func to_delete() -> Array:
	## The size that is open, or else what is selected.
	if not sizing.is_empty() and not sizing["is_new"]:
		return [sizing["size"]["id"]]
	return selection().filter(func(id: String) -> bool: return id != State.ORIGIN)


func delete() -> void:
	var ids := to_delete()
	sizing = {}
	session.delete(ids)


func construction() -> Variant:
	## Whether all the selected lines are helpers; null when no line is selected.
	var lines: Array = parts()["lines"]
	return null if lines.is_empty() else lines.all(func(l: Dictionary) -> bool: return l.get("construction", false))


func toggle_construction() -> void:
	var on: Variant = construction()
	if on != null:
		session.change(parts()["lines"].filter(func(l: Dictionary) -> bool: return l.get("construction", false) == on)
				.map(func(l: Dictionary) -> Dictionary: return Steps.set_line(l["id"], not on)))


func relate(relation: Dictionary) -> void:
	said = ""
	sizing = {}
	var old := _replaced()
	to_part = null
	if old.is_empty() or is_same(relation, session.refusal.get("instead")):
		session.relate(relation)
	else:
		# The new one comes first: a point that nothing holds or uses is taken away with the old one.
		session.change([Steps.add_relation(Steps.named(relation, session.drawing.new_id(), {})), old])


func _replaced() -> Dictionary:
	## The step that takes away what a new relation or size to the part takes the place of, or {}.
	var old := PartOffers.to_replace(_state(), selection()) if to_part != null else {}
	return {} if old.is_empty() else Steps.delete([old["id"]])


func _offered_to_part() -> Dictionary:
	var old := PartOffers.to_replace(_state(), selection())
	var p := parts()
	return PartOffers.offered(_state(), old.get("points", p["points"]), old.get("lines", p["lines"].map(func(l: Dictionary) -> String: return l["id"])), to_part,
			Callable() if not old.is_empty() or not session.is_settled() else Words.list(session.answer, "free_point_ids").has, old.get("value", NAN))


func sizes_to_add() -> Array:
	return _offered_to_part()["sizes"] if to_part != null else Things.offered_sizes(_state(), selection())


func relations_to_add() -> Array:
	if to_part != null:
		return _offered_to_part()["relations"]
	return Things.offered_relations(_state(), selection(), func(id: String) -> bool:
		return not session.is_settled() or Words.list(session.answer, "free_point_ids").has(id))


# Typing a size.

func size_to_type() -> Dictionary:
	## The size the digits are for: the open one, or the one that typing would open. {} when there is none.
	if not sizing.is_empty():
		return sizing["size"]
	var p := parts()
	if to_part == null and p["points"].is_empty() and p["lines"].size() == 1:
		for z in _state().sizes:
			if z["kind"] == "length" and z["lines"] == [p["lines"][0]["id"]]:
				return z
	var offers := sizes_to_add()
	return {} if offers.is_empty() else offers[0]


func start_size(z: Dictionary) -> void:
	said = ""
	sizing = {"size": z, "is_new": _state().size(z["id"]) == null, "digits": ""}


func cancel_size() -> void:
	sizing = {}


func key(k: String) -> void:
	## "0" to "9", ".", or "<" to take the last one off.
	said = ""
	if sizing.is_empty():
		var z := size_to_type()
		if z.is_empty() or k == "<":
			return
		start_size(z)
	var d: String = sizing["digits"]
	if k == "<":
		d = d.left(-1) if d.length() > 1 else ""
	elif d.length() < NO_MORE_THAN and not (k == "." and d.contains(".")):
		d = "0." if k == "." and d == "" else d + k
	sizing["digits"] = d


func set_size() -> void:
	## Keeps the size that is open: as typed, or with nothing typed as it is now.
	said = ""
	if sizing.is_empty():
		return
	var typed: String = sizing["digits"]
	var z: Dictionary = sizing["size"]
	if typed == "" and not sizing["is_new"]:
		cancel_size()
		return
	if typed == "" and session.drawing.is_guessed():
		said = BUSY # "as it is" is known when the server has answered
		return
	var value: float = z["value"] if typed == "" else typed.to_float()
	var is_new: bool = sizing["is_new"]
	var old := _replaced() if is_new else {}
	sizing = {}
	to_part = null
	if is_new:
		session.change([Steps.add_size(z.merged({"id": session.drawing.new_id(), "value": value}, true))] + ([] if old.is_empty() else [old]))
	else:
		session.set_size(z["id"], value)


# Words.

static func place_words(p: PackedFloat64Array) -> String:
	return ", ".join(range(3).map(func(k: int) -> String: return "%s %s" % [G.AXIS_NAMES[k], G.plain_number(p[k])]))


static func _count(n: int, thing: String) -> String:
	return "%d %s%s" % [n, thing, "" if n == 1 else "s"]


func says() -> String:
	## What to do now, or what was selected.
	if said != "":
		return said
	if not sizing.is_empty():
		var z: Dictionary = sizing["size"]
		if sizing["digits"] == "":
			return "%s: type it, or Set to keep it as it is" % Words.size_name(z) if sizing["is_new"] else "%s: type it, then Set" % Words.size(z)
		return "%s: %s%s, then Set" % [Words.size_name(z), sizing["digits"], "°" if Words.is_angle(z) else " mm"]
	return selected()


func selected() -> String:
	## What is selected, in a few words.
	var state := _state()
	var chosen := selection()
	if chosen.is_empty():
		return "Pull the trigger on a line or a point to select it"
	if to_part != null:
		var offered := _offered_to_part()
		return "With %s%s" % [PartOffers.words(to_part), ": nothing to add" if offered["sizes"].is_empty() and offered["relations"].is_empty() else ""]
	if session.lost().has(chosen[0]):
		return "What this follows of the part is gone. Pull on something else of the part, or delete it"
	if state.relation(chosen[0]) != null:
		return Words.relation(state, state.relation(chosen[0]))
	if state.size(chosen[0]) != null:
		return Words.size(state.size(chosen[0]))
	var p := parts()
	var points: Array = p["points"]
	var lines: Array = p["lines"]
	if lines.is_empty():
		if points.size() == 1:
			if points[0] == State.ORIGIN:
				return "The origin"
			var radius := Bends.bend_radius(state, points[0])
			return ("A point at %s" % place_words(state.place_of(points[0]))) + ("" if is_nan(radius) else ", bent with radius %s" % G.plain_number(radius, 2))
		if points.size() == 2:
			return "2 points, %s mm apart" % G.plain_number(G.dist(state.place_of(points[0]), state.place_of(points[1])), 2)
		return _count(points.size(), "point")
	if not points.is_empty():
		return "%s and %s" % [_count(lines.size(), "line"), _count(points.size(), "point")]
	var length := 0.0
	var axis := -1
	for l in lines:
		var ends := state.ends_of(l)
		length += G.dist(ends[0], ends[1])
		axis = G.axis_of(G.sub(ends[1], ends[0]))
	var mm := "%s mm" % G.plain_number(length, 2)
	if lines.size() > 1:
		return "%d lines, %s in all" % [lines.size(), mm]
	return "A sloping line, " + mm if axis < 0 else "A line along %s, %s" % [G.AXIS_NAMES[axis], mm]


# The options panel.

func options() -> Array:
	## As the Properties panel takes them: what is to blame, what the selection has, what it can be given, and Delete.
	var state := _state()
	var list := []
	_offers.clear()
	var open: String = "" if sizing.is_empty() or sizing["is_new"] else sizing["size"]["id"]
	var show := func(id: String, group: String) -> void:
		var z: Variant = state.size(id)
		var r: Variant = state.relation(id)
		if z != null or r != null:
			list.append({"id": "s3:" + id, "text": Words.size(z) if z != null else Words.relation(state, r), "toggle": true, "per_row": 1, "group": group,
					"pressed": id == open or selection().has(id)})
	var blamed := {}
	for id in session.blamed():
		blamed[id] = true
	for id in blamed:
		show.call(id, "Do not go together")
	var instead: Variant = session.refusal.get("instead")
	if instead != null:
		_offers["s3_instead"] = instead
		list.append({"id": "s3_instead", "text": "Instead: %s" % Words.relation(state, instead), "group": "Do not go together", "wide": true})
	if selection().is_empty():
		return list
	var about := Things.about(state, selection())
	for key in ["sizes", "relations"]:
		var ids: Array = selection().filter(state.size if key == "sizes" else state.relation) + about[key].map(func(one: Dictionary) -> String: return one["id"])
		var shown := blamed.duplicate()
		for id in ids:
			if not shown.has(id):
				shown[id] = true
				show.call(id, "Sizes" if key == "sizes" else "Kept")
	var n := 0
	var instead_of_it := not _replaced().is_empty()
	for z in sizes_to_add():
		_offers["s3_size:%d" % n] = z
		var is_open: bool = not sizing.is_empty() and sizing["is_new"] and Things.same_size(state.with({"sizes": [sizing["size"]]}), z) != null
		list.append({"id": "s3_size:%d" % n, "text": Words.size(z), "toggle": true, "per_row": 1, "group": "Put it there instead" if instead_of_it else "Add a size", "pressed": is_open})
		n += 1
	n = 0
	for r in relations_to_add():
		_offers["s3_rel:%d" % n] = r
		list.append({"id": "s3_rel:%d" % n, "text": Words.relation(state, r), "group": "Put it there instead" if instead_of_it else "Add a relation"})
		n += 1
	if construction() != null:
		list.append({"id": "s3_construction", "text": "Construction", "toggle": true, "per_row": 1, "group": "Change", "pressed": construction()})
	list.append({"id": "s3_delete", "text": "Delete", "group": "Change", "disabled": to_delete().is_empty()})
	list.append({"id": "s3_clear", "text": "Select none", "group": "Change"})
	return list


func on_option(id: String) -> bool:
	## False when it is not one of these.
	match id:
		"s3_delete":
			delete()
		"s3_clear":
			clear()
		"s3_construction":
			toggle_construction()
		_:
			if id.begins_with("s3:"):
				choose(id.trim_prefix("s3:"))
			elif id.begins_with("s3_size:") and _offers.has(id):
				start_size(_offers[id])
			elif _offers.has(id):
				relate(_offers[id])
			else:
				return false
	return true
