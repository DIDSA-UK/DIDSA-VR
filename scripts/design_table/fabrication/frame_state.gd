extends RefCounted
## All that a fabrication stores, and what the server takes whole with each change: DIDSA-CAD's `client/lib/fabrication/fabrication_state.dart` in GDScript. It holds the
## JSON it was read from, so what a newer server adds goes back as it came. None is ever changed in place: every change gives a new one.
##
## Its parts are plain Dictionaries, as the server writes them:
##   a section of the frame  {key, section, material}          a CHOICE of one is the same without the key
##   a source                {id, section, line} or {id, section, sketch_feature_id, except}
##   what is chosen for a member  {section, up, turn, mirror, anchor, shift}
##   a joint                 {ends, kind, order, radius, gap}
## A LINE (what the laser is on) is made by frame_lines.gd: {key, ref, member, sketch, sketch_id, line_id} or, for an edge, {key, ref, body_id, edge}.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")

var json: Dictionary


func _init(from: Dictionary = {}) -> void:
	json = from if not from.is_empty() else {"sections": [], "sources": [], "members": {}, "joints": [], "gap": 0.0}


# --- Reading ---------------------------------------------------------------------------

static func same_json(a: Variant, b: Variant) -> bool:
	## Whether two values read from JSON say the same: 5 and 5.0 do.
	if a is Dictionary and b is Dictionary:
		if a.size() != b.size():
			return false
		for k in a:
			if not b.has(k) or not same_json(a[k], b[k]):
				return false
		return true
	if a is Array and b is Array:
		if a.size() != b.size():
			return false
		for i in a.size():
			if not same_json(a[i], b[i]):
				return false
		return true
	if (a is int or a is float) and (b is int or b is float):
		return float(a) == float(b)
	return typeof(a) == typeof(b) and a == b


func same(other: FrameState) -> bool:
	return other == self or other != null and same_json(json, other.json)


func sections() -> Array:
	return _list("sections")


func sources() -> Array:
	return _list("sources")


func joints() -> Array:
	return _list("joints")


func _list(key: String) -> Array:
	return json[key] if json.get(key) is Array else []


func members() -> Dictionary:
	return json["members"] if json.get("members") is Dictionary else {}


func gap() -> float:
	## Left open at every joint that has none of its own, in mm.
	return number(json.get("gap"))


func is_empty() -> bool:
	return sources().is_empty()


static func number(v: Variant, otherwise := 0.0) -> float:
	return float(v) if v is float or v is int else otherwise


static func half_size(section: Dictionary) -> float:
	## Half of its larger side, in mm: how far from its line a member can be pointed at.
	var dims: Dictionary = section.get("dims", {})
	var most := maxf(number(dims.get("h")), maxf(number(dims.get("b")), number(dims.get("d"))))
	return most * 0.5 if most > 0.0 else 25.0


func section_by_key(key: Variant) -> Dictionary:
	for s in sections():
		if key != null and str(s["key"]) == str(key):
			return s
	return {}


static func choice_of_section(section: Dictionary) -> Dictionary:
	## A section of a frame as a choice: without the key it has there.
	return {} if section.is_empty() else {"section": section["section"], "material": section.get("material")}


static func member_id(of: String) -> String:
	## The server's rule: `of` is "<sketch feature>/<line>", or for an edge the id of its source.
	return "m" + of.sha1_text().left(12)


static func _texts(value: Variant, out: Dictionary) -> void:
	if value is Dictionary:
		for key in value:
			_texts(key, out)
			_texts(value[key], out)
	elif value is Array:
		for one in value:
			_texts(one, out)
	elif value is String and value.length() < 100:
		out[value] = true


static func members_renamed(value: Variant, made: Variant, old: String, new: String) -> Variant:
	## A copy of `value` (requests that name members) for when a sketch was made again (Redo) and is `new` in place of `old`: a member's id is worked out from its sketch's, so
	## it is another one now. Which line an id was for can not be read from it: every word of `made` (what the sketch was made from) and of `value` (its later changes) is tried.
	var words := {}
	_texts(made, words)
	_texts(value, words)
	var now := {}
	for word in words:
		now[member_id(line_key(old, word))] = member_id(line_key(new, word))
	return _swapped(value, now, RegEx.create_from_string("m[0-9a-f]{12}"))


static func _swapped(value: Variant, now: Dictionary, ids: RegEx) -> Variant:
	if value is Dictionary:
		var out := {}
		for key in value:
			out[_swapped(key, now, ids)] = _swapped(value[key], now, ids)
		return out
	if value is Array:
		return value.map(func(one: Variant) -> Variant: return _swapped(one, now, ids))
	if value is String:
		var out: String = value
		for m in ids.search_all(value): # (alone, with an end, or in the name of a body)
			out = out.replace(m.get_string(), now.get(m.get_string(), m.get_string()))
		return out
	return value


static func line_key(sketch: Variant, line: Variant) -> String:
	return "%s/%s" % [sketch, line]


static func edge_key(body: Variant, edge: Variant) -> String:
	return "edge:%s/%d" % [body, int(edge)]


static func whole_sketch_of(source: Dictionary) -> String:
	## The sketch that a source takes whole; "" for one line.
	return str(source["sketch_feature_id"]) if source.get("line") == null and source.get("sketch_feature_id") != null else ""


static func source_line_key(source: Dictionary) -> String:
	## The `key` of the line a source names; "" for a whole sketch.
	if not source.get("line") is Dictionary:
		return ""
	var ref: Dictionary = source["line"]
	if ref.get("edge_ref") is Dictionary:
		return edge_key(ref["edge_ref"].get("body_id"), ref["edge_ref"].get("index", -1))
	var in_3d: Variant = ref.get("sketch_3d_ref")
	if in_3d is Dictionary: # (the nested way to write it)
		return line_key(in_3d.get("feature_id"), in_3d.get("entity_id"))
	if ref.get("sketch_id") != null:
		return line_key(ref["sketch_id"], ref.get("entity_id"))
	return line_key(ref.get("sketch_3d_feature_id"), ref.get("sketch_3d_line_id"))


static func excepted(source: Dictionary) -> Array:
	## Lines of a whole sketch that are no members.
	return source["except"] if source.get("except") is Array else []


func whole_source_of(sketch: String) -> Dictionary:
	for s in sources():
		if sketch != "" and whole_sketch_of(s) == sketch:
			return s
	return {}


func takes(line: Dictionary) -> bool:
	return Taken.new(sources()).takes(line)


## Which lines the sources of a state take: for asking about many lines.
class Taken:
	extends RefCounted
	var _single := {}
	var _whole := {} ## sketch -> what is left out by all who take it

	func _init(sources: Array) -> void:
		for s in sources:
			var key := FrameState.source_line_key(s)
			var sketch := FrameState.whole_sketch_of(s)
			if key != "":
				_single[key] = true
			elif sketch != "":
				var left_out := {}
				for id in FrameState.excepted(s):
					if not _whole.has(sketch) or _whole[sketch].has(str(id)):
						left_out[str(id)] = true
				_whole[sketch] = left_out

	func takes(line: Dictionary) -> bool:
		return _single.has(line["key"]) or (line.has("sketch") and _whole.has(line["sketch"]) and not _whole[line["sketch"]].has(line["line_id"]))


func member_of_line(line: Dictionary) -> String:
	## The member that a line is, or would be; "" for an edge that is none.
	if line.has("sketch"):
		return line["member"]
	for s in sources():
		if source_line_key(s) == line["key"]:
			return member_id(str(s["id"]))
	return ""


func choice_of(member: String) -> Dictionary:
	return members()[member] if members().get(member) is Dictionary else {}


static func turn_of(choice: Dictionary) -> float:
	## In degrees, counterclockwise as seen from the end the line runs to.
	return number(choice.get("turn"))


static func mirrored(choice: Dictionary) -> bool:
	return choice.get("mirror") == true


static func anchor_of(choice: Dictionary) -> Variant:
	## Where the line runs in the section: 1 to 9 as on a phone's keys, "centroid" or "origin".
	var at: Variant = choice.get("anchor")
	return int(at) if at is float or at is int else (5 if at == null else at)


static func shift_of(choice: Dictionary) -> Vector2:
	var s: Variant = choice.get("shift")
	return Vector2(number(s[0]), number(s[1])) if s is Array and s.size() == 2 else Vector2.ZERO


# --- Changing: sections and lines --------------------------------------------------------

func _with(changed: Dictionary) -> FrameState:
	var next := json.duplicate()
	next.merge(changed, true)
	return FrameState.new(next)


func with_section(choice: Dictionary) -> Array:
	## [this with `choice` among its sections, its key]: that of an equal one if there is one.
	var used := {}
	for s in sections():
		if same_json(choice_of_section(s), choice_of_section(choice)):
			return [self, str(s["key"])]
		used[str(s["key"])] = true
	var n := 1
	while used.has("s%d" % n):
		n += 1
	var added := {"key": "s%d" % n}
	added.merge(choice_of_section(choice))
	return [_with({"sections": sections() + [added]}), added["key"]]


func _tidied() -> FrameState:
	## Without the sections that no line and no member uses.
	var used := {}
	for s in sources():
		used[str(s["section"])] = true
	for m in members().values():
		if m is Dictionary and m.get("section") != null:
			used[str(m["section"])] = true
	var kept := sections().filter(func(s: Dictionary) -> bool: return used.has(str(s["key"])))
	return self if kept.size() == sections().size() else _with({"sections": kept})


static func _changed(of: Dictionary, with: Dictionary) -> Dictionary:
	var next := of.duplicate()
	next.merge(with, true)
	return next


func with_lines(lines: Array, choice: Dictionary, new_id: Callable) -> FrameState:
	## Adds lines in a section; those that are in already stay as they are. `new_id` makes the id of a source.
	var added_section := with_section(choice)
	var with_it: FrameState = added_section[0]
	var key: String = added_section[1]
	var all := with_it.sources()
	var taken := Taken.new(all)
	var back_in := {} # index of a whole sketch -> its lines that come back
	var added := []
	var seen := {}
	for line in lines:
		if seen.has(line["key"]) or taken.takes(line):
			continue
		seen[line["key"]] = true
		# Taken out of a whole sketch before: in again as part of it, unless it is to have another section.
		var whole := -1
		if line.has("sketch"):
			whole = all.find_custom(func(s: Dictionary) -> bool: return whole_sketch_of(s) == line["sketch"] and str(s["section"]) == key and excepted(s).has(line["line_id"]))
		if whole >= 0:
			back_in.get_or_add(whole, []).append(line["line_id"])
		else:
			added.append({"id": new_id.call(), "section": key, "line": line["ref"]})
	if back_in.is_empty() and added.is_empty():
		return self
	var next := []
	for i in all.size():
		next.append(all[i] if not back_in.has(i) else _changed(all[i], {"except": excepted(all[i]).filter(func(id: Variant) -> bool: return not back_in[i].has(id))}))
	return with_it._with({"sources": next + added})._tidied()


func without_line(line: Dictionary) -> FrameState:
	## Takes a line out, with what was chosen for its member. What was chosen for its corners stays, for when it comes back.
	var kept := members().duplicate()
	var left := []
	for s in sources():
		if source_line_key(s) == line["key"]:
			kept.erase(line["member"] if line.has("sketch") else member_id(str(s["id"])))
		elif line.has("sketch") and whole_sketch_of(s) == line["sketch"] and not excepted(s).has(line["line_id"]):
			kept.erase(line["member"])
			left.append(_changed(s, {"except": excepted(s) + [line["line_id"]]}))
		else:
			left.append(s)
	return _with({"sources": left, "members": kept})._tidied()


func without_source(id: String, member_ids: Array = []) -> FrameState:
	## Takes out a lost line, or a whole sketch. `member_ids`: its members, as the server told them.
	return _with({"sources": sources().filter(func(s: Dictionary) -> bool: return str(s["id"]) != id), "members": _less(member_ids)})._tidied()


func _less(member_ids: Array) -> Dictionary:
	var kept := members().duplicate()
	for id in member_ids:
		kept.erase(id)
	return kept


func with_whole_sketch(sketch: String, sketch_id: String, choice: Dictionary, new_id: Callable) -> FrameState:
	## Takes every line of a sketch, also those drawn later. Lines of it that are members already keep the section they have. `sketch_id`: of a 2D one, else "".
	var added := with_section(choice)
	var with_it: FrameState = added[0]
	var key: String = added[1]
	var all := with_it.sources()
	var prefix := line_key(sketch_id if sketch_id != "" else sketch, "")
	var of_it := func(s: Dictionary) -> bool: return source_line_key(s).begins_with(prefix)
	var whole := whole_source_of(sketch)
	if whole.is_empty():
		# The later source of a line wins, so the whole sketch goes before its own lines that have another section.
		var at := all.find_custom(of_it)
		at = all.size() if at < 0 else at
		var rest := all.slice(at).filter(func(s: Dictionary) -> bool: return not (of_it.call(s) and str(s["section"]) == key))
		return with_it._with({"sources": all.slice(0, at) + [{"id": new_id.call(), "section": key, "sketch_feature_id": sketch, "except": []}] + rest})._tidied()
	var single := {}
	for s in all:
		if of_it.call(s):
			single[source_line_key(s)] = true
	var back := excepted(whole).filter(func(id: Variant) -> bool: return not single.has(prefix + str(id)))
	if str(whole["section"]) == key:
		return with_it._with({"sources": all.map(func(s: Dictionary) -> Dictionary:
			return s if s["id"] != whole["id"] else _changed(s, {"except": excepted(s).filter(func(id: Variant) -> bool: return not back.has(id))}))})._tidied()
	if back.is_empty():
		return self
	return with_it._with({"sources": all + back.map(func(id: Variant) -> Dictionary: return {"id": new_id.call(), "section": key, "line": line_ref(sketch, sketch_id, str(id))})})


static func line_ref(sketch: String, sketch_id: String, line_id: String) -> Dictionary:
	## A line of a sketch as a source names it.
	if sketch_id != "":
		return {"sketch_id": sketch_id, "entity_type": "line", "entity_id": line_id}
	return {"sketch_3d_feature_id": sketch, "sketch_3d_line_id": line_id}


func without_sketch(sketch: String, sketch_id: String, member_ids: Array = []) -> FrameState:
	## Without anything of a sketch.
	var prefix := line_key(sketch_id if sketch_id != "" else sketch, "")
	return _with({"sources": sources().filter(func(s: Dictionary) -> bool: return whole_sketch_of(s) != sketch and not source_line_key(s).begins_with(prefix)),
			"members": _less(member_ids)})._tidied()


# --- Changing: members and joints ----------------------------------------------------------

func with_members(ids: Array, change: Callable) -> FrameState:
	## With `change.call(member, what is chosen for it)` for each of `ids`: it gives the keys that become something else.
	var next := members().duplicate()
	for id in ids:
		next[id] = _changed(choice_of(id), change.call(id, choice_of(id)))
	return _with({"members": next})._tidied()


func with_member_sections(choices: Dictionary, source_of: Callable) -> FrameState:
	## Makes each member of `choices` (member -> section choice) of that section. `source_of`: the source of a member, whose own section needs no choice.
	var next: FrameState = self
	var keys := {}
	for id in choices:
		var added := next.with_section(choices[id])
		next = added[0]
		keys[id] = added[1]
	var own := {}
	for s in next.sources():
		own[str(s["id"])] = str(s["section"])
	return next.with_members(keys.keys(), func(id: String, _was: Dictionary) -> Dictionary:
		return {"section": null if own.get(source_of.call(id)) == keys[id] else keys[id]})


func with_gap(mm: float) -> FrameState:
	return _with({"gap": mm})


func choice_for(ends: Array) -> Dictionary:
	## The choice that is in force where these ends meet ({} for none): the server's rule (`layout.choice_for`).
	var best := {}
	var most := 1
	var share := 0.0
	for choice in joints():
		var own: Array = choice["ends"]
		var there := own.filter(ends.has).size()
		var part := float(there) / maxi(own.size(), 1)
		if there > most or there == most and there >= 2 and part > share:
			best = choice
			most = there
			share = part
	return best


func with_joint(choice: Dictionary, at: Array = []) -> FrameState:
	## With a choice, in the place of those that name none but its ends. `at`: all the ends that meet there. A choice for only some of them
	## takes the place of every choice that counts there: one that names more of them would go before it (`choice_for`).
	var ends: Array = choice["ends"]
	var of_some := not at.all(ends.has)
	return _with({"joints": joints().filter(func(j: Dictionary) -> bool:
		return not (j["ends"] as Array).all(ends.has) and not (of_some and (j["ends"] as Array).filter(at.has).size() > 1)) + [choice]})


func without_joint(ends: Array) -> FrameState:
	## Without the choices that count where these ends meet: that corner is made the usual way.
	return _with({"joints": joints().filter(func(j: Dictionary) -> bool: return (j["ends"] as Array).filter(ends.has).size() < 2)})


static func joint_choice(ends: Array, kind: String, order: Variant = null, radius: Variant = null, own_gap: Variant = null) -> Dictionary:
	## `radius` of a bend: null is that of the sketch. `own_gap`: null is the frame's.
	return {"ends": ends, "kind": kind, "order": order, "radius": radius, "gap": own_gap}


static func member_of_end(end: String) -> String:
	## "<member>" of "<member>:a", ":b" or ":on".
	return end.left(end.rfind(":"))


static func _same_ends(a: Array, b: Array) -> bool:
	return a.all(b.has) and b.all(a.has)


static func _same_corner(a: Array, b: Array) -> bool:
	## Whether choices for these ends are for one corner: an end is at one only, but the way along a member (":on") can be at several.
	var both := a.filter(b.has)
	return both.size() > 1 or both.any(func(end: String) -> bool: return not end.ends_with(":on"))


func with_changes(before: FrameState, after: FrameState, but_not: Array = []) -> FrameState:
	## This with what was changed from `before` to `after`, but nothing of the sources `but_not`.
	var had := {}
	for s in before.sources():
		had[str(s["id"])] = s
	var has := {}
	for s in after.sources():
		has[str(s["id"])] = true
	var next: FrameState = self
	for id in had:
		if not has.has(id):
			next = next.without_source(id)
	for s in after.sources():
		var id := str(s["id"])
		if had.has(id) and same_json(s, had[id]) or but_not.has(id):
			continue
		var added := next.with_section(choice_of_section(after.section_by_key(s["section"])))
		var all: Array = added[0].sources().duplicate()
		var changed := _changed(s, {"section": added[1]})
		var at := all.find_custom(func(old: Dictionary) -> bool: return str(old["id"]) == id)
		if at < 0:
			all.append(changed)
		else:
			all[at] = changed
		next = added[0]._with({"sources": all})
	var ids := before.members().duplicate()
	ids.merge(after.members())
	for id in ids:
		var was := before.choice_of(id)
		var now := after.choice_of(id)
		if same_json(was, now):
			continue
		var kept := next.members().duplicate()
		if not after.members().has(id):
			kept.erase(id)
			next = next._with({"members": kept})
			continue
		# Only what was changed: the server may have filled in the rest.
		var changed := next.choice_of(id).duplicate()
		for key in now:
			if not same_json(now[key], was.get(key)):
				changed[key] = now[key]
		if now.get("section") != was.get("section"):
			var section := after.section_by_key(now.get("section"))
			changed["section"] = null
			if not section.is_empty():
				var added := next.with_section(choice_of_section(section))
				next = added[0]
				changed["section"] = added[1]
		kept[id] = changed
		next = next._with({"members": kept})
	if not same_json(before.joints(), after.joints()):
		var gone := before.joints().filter(func(j: Dictionary) -> bool: return not after.joints().any(func(o: Dictionary) -> bool: return _same_ends(o["ends"], j["ends"])))
		next = next._with({"joints": next.joints().filter(func(j: Dictionary) -> bool: return not gone.any(func(o: Dictionary) -> bool: return _same_ends(o["ends"], j["ends"])))})
		for j in after.joints():
			if before.joints().any(func(o: Dictionary) -> bool: return same_json(o, j)):
				continue
			# What another change chose meanwhile for the same corner would count in its place.
			next = next._with({"joints": next.joints().filter(func(o: Dictionary) -> bool:
				return after.joints().any(func(a: Dictionary) -> bool: return _same_ends(a["ends"], o["ends"])) or not _same_corner(o["ends"], j["ends"]))})
			next = next.with_joint(j)
	if after.gap() != before.gap():
		next = next.with_gap(after.gap())
	return next._tidied()
