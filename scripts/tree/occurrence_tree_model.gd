extends RefCounted
## The Assembly Tree's logic with no nodes and no network (V-7 = phase T1 of docs/feature-tree-review-2026-11-11.md), so it can be unit tested and, in phase T2,
## shared by the world, room and table trees: rows from the backend's OccurrenceResponse dicts, the instance names ("Bolt <2>"), the occurrence-id path of a
## row (what selects the right node when a sub-assembly is placed twice: B1), the state icon of a row, and which actions a row gets and why one is greyed.
##
## A row: {id, name, base_name, override, named, resolved_part_id, children (null = not fetched), expanded, fixed, backend_hidden, suppressed, missing, path, status}
##   id         the occurrence id within its parent Part ("" for the root row)
##   path       the occurrence ids from the scope's root down to this row (empty for the root row): group_index.gd's `group_path` of the nodes it stands for
##   status     the backend's constraint status for it ("fixed" / "fully_constrained" / "under_constrained" / "over_constrained"), or "" when not known
##   missing    the occurrence's file could not be found (no resolved Part)
##   state      (rows built from GET /parts/{id}/assembly-tree) the one state slot of the spec, section 5: missing / cycle / broken / over_constrained / near / unsaved /
##              under_constrained / fixed / fully_constrained / none; state_icon and state_hint use it when it is there, and the older `status` + `fixed` rules when not
##
## The second half of this file is DIDSA-CAD docs/assembly-tree/spec.md (the contract both clients follow), as pure functions over the endpoint's response dicts:
## display names, grouping, the state slot, problem counts, visible_rows (section 7) and reveal_keys (section 8). tests/occurrence_tree_model.gd runs every case of
## tests/fixtures/assembly_tree_vectors.json (a byte-for-byte copy of the file DIDSA-CAD generates) against them.

const OriginPick := preload("res://scripts/origin_pick.gd") ## O5b: Mate to origin's refusal words
const BuildTree := preload("res://scripts/design_table/build_tree.gd") ## C9: the one naming of a part's features ("Extrude 1"), the design table's
const KIND_ROOT := "root"
const KIND_TOP := "top" ## a placed occurrence of the root
const KIND_NESTED := "nested" ## a placed occurrence inside a sub-assembly (editing it edits every placement of that sub-assembly)
const KIND_MISSING := "missing"


static func rows_from_occurrences(occurrences: Array, parent_path: Array) -> Array:
	## OccurrenceResponse-shaped dicts -> rows (children not fetched yet). `parent_path`: the path of the row these hang under.
	var rows: Array = []
	for occ in occurrences:
		var resolved := str(occ.get("resolved_part_id", "")) if occ.get("resolved_part_id") != null else ""
		var id := str(occ.get("id", ""))
		var override_name = occ.get("name_override")
		var named: bool = override_name != null and str(override_name) != ""
		var label: String = str(override_name) if named else "Component %d" % (rows.size() + 1) # (spec section 3 rule 1.4; the Part's name replaces it once read)
		rows.append({
			"id": id,
			"name": label,
			"base_name": label,
			"override": named, # the user gave this placement its own name: never renamed "<n>"
			"named": named, # false = still the placeholder; the Part's own name replaces it once read
			"placeholder": not named, # base_name is "Component N", not a name: it is never given an "<n>" suffix
			"resolved_part_id": resolved,
			"children": null,
			"expanded": false,
			"fixed": bool(occ.get("fixed", false)),
			"backend_hidden": bool(occ.get("hidden", false)),
			"suppressed": bool(occ.get("suppressed", false)),
			"missing": resolved == "",
			"path": parent_path + [id],
			"status": "",
		})
	return rows


static func apply_instance_names(rows: Array) -> void:
	## Siblings that place the same Part, with no name of their own, are told apart SOLIDWORKS style: "Bolt <1>", "Bolt <2>" (owner, 11 Nov). A Part placed
	## once keeps its plain name. Run again whenever the Part names arrive.
	var by_part := {}
	for row in rows:
		if bool(row.get("override", false)) or str(row.get("resolved_part_id", "")) == "" or bool(row.get("placeholder", false)):
			continue # (a placeholder "Component N" is not numbered "<n>": it is not a name yet)
		by_part[row["resolved_part_id"]] = (by_part.get(row["resolved_part_id"], []) as Array) + [row]
	for part_id in by_part:
		var group: Array = by_part[part_id]
		if group.size() < 2:
			for row in group:
				row["name"] = str(row["base_name"])
			continue
		for i in group.size():
			group[i]["name"] = "%s <%d>" % [str(group[i]["base_name"]), i + 1]


static func kind_of(row: Dictionary) -> String:
	if str(row.get("id", "")) == "":
		return KIND_ROOT
	if bool(row.get("missing", false)):
		return KIND_MISSING
	return KIND_TOP if (row.get("path", []) as Array).size() <= 1 else KIND_NESTED


static func state_icon(row: Dictionary) -> String:
	## The one icon a row wears (the flat app's rules): pin = fixed, lock = fully constrained, open lock = under-constrained, warning = over-constrained or a
	## missing file, "" = free and unmated. The backend's `fixed` flag decides when the constraint status is not known.
	if row.has("state"):
		return state_icon_for(str(row["state"]))
	if bool(row.get("missing", false)):
		return "warning"
	match str(row.get("status", "")):
		"fixed":
			return "pin"
		"fully_constrained":
			return "lock"
		"under_constrained":
			return "lock_open"
		"over_constrained":
			return "warning"
	return "pin" if bool(row.get("fixed", false)) else ""


static func state_hint(row: Dictionary, dof: int = -1) -> String:
	if row.has("state") and not bool(row.get("suppressed", false)):
		return state_hint_for(str(row["state"]), dof)
	if bool(row.get("missing", false)):
		return "missing file"
	if bool(row.get("suppressed", false)):
		return "suppressed"
	match str(row.get("status", "")):
		"fixed":
			return "fixed"
		"fully_constrained":
			return "fully constrained"
		"under_constrained":
			return "under-constrained" + (" (%d DOF)" % dof if dof >= 0 else "")
		"over_constrained":
			return "over-constrained"
	return "fixed" if bool(row.get("fixed", false)) else ""


static func set_note(rows: Array, row: Dictionary) -> String:
	## M5: what a row says about its rigid set (`row["rigid_set"]`, the backend's id = the set's lead occurrence): the lead "moves with N other part(s)", the rest
	## "moves with <lead name>"; "" outside a set. `rows` are the rows of the same level.
	var set_id := str(row.get("rigid_set", ""))
	if set_id == "":
		return ""
	if set_id == str(row.get("id", "")):
		var others := 0
		for r in rows:
			if str(r.get("rigid_set", "")) == set_id and r != row:
				others += 1
		return "moves with %d other part%s" % [others, "" if others == 1 else "s"] if others > 0 else ""
	for r in rows:
		if str(r.get("id", "")) == set_id:
			return "moves with %s" % str(r.get("name", "the lead"))
	return "moves with other parts"


static func set_colour_index(rows: Array, set_id: String) -> int:
	## M5: one colour slot per rigid set at a level (the set's place among the level's sets sorted by id); -1 outside a set.
	if set_id == "":
		return -1
	var ids: Array = []
	for r in rows:
		var sid := str(r.get("rigid_set", ""))
		if sid != "" and not ids.has(sid):
			ids.append(sid)
	ids.sort()
	return ids.find(set_id)


static func actions_for(row: Dictionary, ctx: Dictionary = {}) -> Array:
	## The bottom bar's actions for a selected row: [{id, label, enabled, why}] in display order. `ctx`: {hidden: bool (every node under the row is hidden in
	## the view), sketches: String ("Show sketches" / "Hide sketches", "" = nothing drawn on it), has_nodes: bool (the row stands for something on screen), room_text: String ("Room" / "Close room" / "Cancel", "" = none),
	## used: int (how many times the row's owner Part is placed: > 1 warns on Delete)}. A greyed action says why.
	var kind := kind_of(row)
	var placed := kind == KIND_TOP or kind == KIND_NESTED
	var has_nodes := bool(ctx.get("has_nodes", false))
	var out: Array = []
	out.append({"id": "fix", "label": "Float" if bool(row.get("fixed", false)) else "Fix", "enabled": placed,
		"why": "" if placed else ("the assembly itself can't be fixed" if kind == KIND_ROOT else "its file is missing")})
	out.append({"id": "hide", "label": "Show" if bool(ctx.get("hidden", false)) else "Hide", "enabled": has_nodes,
		"why": "" if has_nodes else "nothing of it is on screen"})
	out.append({"id": "isolate", "label": "Isolate", "enabled": has_nodes, "why": "" if has_nodes else "nothing of it is on screen"})
	if str(ctx.get("sketches", "")) != "": # (only where there are some)
		out.append({"id": "sketches", "label": str(ctx["sketches"]), "enabled": true, "why": ""})
	var origin_why := "its file is missing"
	match kind:
		KIND_ROOT:
			origin_why = OriginPick.mate_to_origin_refusal(false, "", false)
		KIND_NESTED:
			origin_why = OriginPick.mate_to_origin_refusal(false, "a/b", false)
		KIND_TOP:
			origin_why = OriginPick.mate_to_origin_refusal(bool(row.get("fixed", false)), str(row.get("id", "")), bool(ctx.get("relaxed", false)))
	out.append({"id": "mate_origin", "label": "Mate to origin", "enabled": origin_why == "", "why": origin_why}) # (O5b, docs/origin-scope.md section 8, D1: three COINCIDENT mates to the assembly's planes; a grounded part says Float it first)
	out.append({"id": "rename", "label": "Rename", "enabled": placed, "why": "" if placed else "only a placed part has its own name"})
	var room_text := str(ctx.get("room_text", ""))
	if room_text != "":
		out.append({"id": "room", "label": room_text, "enabled": true, "why": ""})
	out.append({"id": "delete", "label": "Delete", "enabled": placed or kind == KIND_MISSING,
		"why": "" if placed or kind == KIND_MISSING else "the assembly itself can't be deleted here"})
	return out


static func delete_warning(row: Dictionary, used: int, shared_owner: bool = false) -> String:
	## What the second press of Delete says besides the mates: deleting an occurrence INSIDE a sub-assembly edits that sub-assembly's Part, so every placement
	## of it changes (B3). "" for a top-level row.
	if (kind_of(row) != KIND_NESTED and not shared_owner) or used < 2: # (`shared_owner`: the tree's root Part is itself placed elsewhere, as a room's is: a top-level row edits it too)
		return ""
	return "edits all %d placements of its assembly" % used


static func delete_hint(row: Dictionary, used: int, shared_owner: bool = false) -> String:
	## What the bar says after the first press of Delete, besides the mates: the placements warning, or (nested row, `used` -1: the read of its assembly's placements
	## failed) that the count is unknown, so a second press is not taken to be safe for want of a warning. "" when there is nothing to say.
	var warning := delete_warning(row, used, shared_owner)
	if warning != "":
		return "Delete %s" % warning
	if (kind_of(row) == KIND_NESTED or shared_owner) and used < 0:
		return "Delete: could not check how many times its assembly is placed (it may change every placement)"
	return ""


static func path_key(path: Array) -> String:
	return "/".join(PackedStringArray(path.map(func(x) -> String: return str(x))))


static func find_row(rows: Array, path: Array) -> Dictionary:
	## The row whose path is `path`, searching the fetched part of the tree ({} if not found or not fetched).
	for row in rows:
		var p: Array = row.get("path", [])
		if p == path:
			return row
		if p.size() < path.size() and path.slice(0, p.size()) == p and row.get("children") != null:
			var inner := find_row(row["children"], path)
			if not inner.is_empty():
				return inner
	return {}


static func merge_children(old_rows: Array, fresh: Array) -> Array:
	## A refreshed level keeps what the user had open: a fresh row takes `expanded` and the fetched `children` of the old row with the same id, and its Part name.
	var by_id := {}
	for row in old_rows:
		by_id[str(row["id"])] = row
	for row in fresh:
		var old: Dictionary = by_id.get(str(row["id"]), {})
		if old.is_empty():
			continue
		if str(old.get("resolved_part_id", "")) == str(row["resolved_part_id"]):
			row["expanded"] = old.get("expanded", false)
			row["children"] = old.get("children")
			if bool(old.get("named", false)) and not bool(row["named"]):
				row["base_name"] = old["base_name"]
				row["name"] = old["base_name"]
				row["named"] = true
				row["placeholder"] = false
	return fresh


static func ancestors_paths(path: Array) -> Array:
	## [[], [a], [a, b]] for the path [a, b, c]: the rows to expand so the last one shows.
	var out: Array = []
	for i in path.size():
		out.append(path.slice(0, i))
	return out


# =====================================================================================================================================================
# The assembly-tree spec (DIDSA-CAD docs/assembly-tree/spec.md): names, grouping, the state slot, problem counts, visible rows, reveal.
# A "node" is one dict of the endpoint's response (section 1); the response itself is the root. Nothing here touches a scene or the network.
# =====================================================================================================================================================

const STATES := ["missing", "cycle", "broken", "over_constrained", "near", "unsaved", "under_constrained", "fixed", "fully_constrained", "none"] ## section 5, most severe first (the contract's order). The client-only state "pending" (a Float whose fresh status has not arrived) is not in it and ranks last
const GROUP_MIN := 4 ## section 4: this many siblings that share an instance key become one group row

static var _uuid_re: RegEx = null
static var _hex_re: RegEx = null


# --- names (section 3) ---------------------------------------------------------------------------------------------------------------------------------

static func looks_generated(text: String) -> bool:
	## Empty or only spaces; a UUID with or without dashes; or 16+ hex digits with an optional 1-6 letter prefix and "-" / "_".
	var t := text.strip_edges()
	if t == "":
		return true
	if _uuid_re == null:
		_uuid_re = RegEx.create_from_string("^[0-9a-fA-F]{8}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{4}-?[0-9a-fA-F]{12}$")
		_hex_re = RegEx.create_from_string("^(?:[A-Za-z]{1,6}[-_])?[0-9a-fA-F]{16,}$")
	return _uuid_re.search(t) != null or _hex_re.search(t) != null


static func file_stem(external_ref) -> String:
	## The last "/" segment of the stored file reference without its last extension ("lib/v1.2/clip.step.didsa" -> "clip.step"; ".washer" keeps its dot); "" when none.
	if external_ref == null:
		return ""
	var seg := str(external_ref).get_slice("/", str(external_ref).count("/"))
	var dot := seg.rfind(".")
	if dot > 0:
		seg = seg.substr(0, dot)
	return seg


static func _has_text(value) -> bool:
	return value != null and str(value).strip_edges() != ""


static func instance_key(node: Dictionary) -> String:
	## Siblings without a name override that place the same Part (or, when missing, the same file) share one key; "" = none.
	if _has_text(node.get("name_override")):
		return ""
	var resolved = node.get("resolved_part_id")
	if resolved != null and str(resolved) != "":
		return "p:" + str(resolved)
	var ref = node.get("external_ref")
	if str(node.get("kind", "")) == "missing" and ref != null and str(ref) != "":
		return "f:" + str(ref)
	return ""


static func with_part_name(file_name: String, part_name) -> String:
	## Spec 3, rule 1.2 (version 6): a file name with the Part's name after it in round brackets when that name is usable (not generated) and differs from the file's (both trimmed,
	## ignoring case): "bracket (Mount plate)"; else the file name alone.
	var p := _trim(str(part_name)) if part_name != null else ""
	if p == "" or looks_generated(p) or p.to_lower() == _trim(file_name).to_lower():
		return file_name
	return "%s (%s)" % [file_name, p]


static func base_name(node: Dictionary, sibling_index: int) -> String:
	## Spec 3, rule 1 for a single node: the name override; else the file name (with the Part's name in round brackets when it differs); else the Part's name; else "Component N"
	## (N = the node's 1-based place among its siblings). A file or Part name that looks generated is skipped. (Version 6: the file comes before the Part's name.)
	if _has_text(node.get("name_override")):
		return str(node["name_override"])
	var file := file_stem(node.get("external_ref"))
	if not looks_generated(file):
		return with_part_name(file, node.get("part_name"))
	var pn = node.get("part_name")
	if pn != null and not looks_generated(str(pn)):
		return str(pn)
	return "Component %d" % (sibling_index + 1)


static func sibling_names(siblings: Array) -> Array:
	## One {label, base, key} per sibling, in order. `base` is the name before any "<n>"; `key` the instance key ("" = none). Version 6: an instance group's base is the file name of its
	## first member (in sibling order) whose file name does not look generated, with the Part's name in round brackets when it differs; else the first usable Part name of a group of a Part
	## (not of a missing file). A group with neither has no key: each member is named alone (base_name). A group of two or more numbers its members after the bracket: "bracket (Mount plate) <2>".
	var keys: Array = siblings.map(func(n): return instance_key(n))
	var members := {} ## instance key -> indices
	for i in siblings.size():
		if keys[i] != "":
			if not members.has(keys[i]):
				members[keys[i]] = []
			(members[keys[i]] as Array).append(i)
	var group_base := {}
	for k in members:
		var idx: Array = members[k]
		var base := ""
		for i in idx:
			var stem := file_stem(siblings[i].get("external_ref"))
			if not looks_generated(stem):
				base = with_part_name(stem, siblings[i].get("part_name"))
				break
		if base == "" and str(k).begins_with("p:"):
			for i in idx:
				var pn = siblings[i].get("part_name")
				if pn != null and not looks_generated(str(pn)):
					base = str(pn)
					break
		if base == "":
			keys = keys.map(func(x): return "" if x == k else x) # neither a usable file name nor Part name: no instance key, each is named alone
		else:
			group_base[k] = base
	var out: Array = []
	var counter := {}
	for i in siblings.size():
		var key: String = keys[i]
		if key == "" or not group_base.has(key):
			var alone := base_name(siblings[i], i)
			out.append({"label": alone, "base": alone, "key": ""})
		else:
			var base: String = group_base[key]
			var size := (members[key] as Array).size()
			counter[key] = int(counter.get(key, 0)) + 1
			out.append({"label": base if size < 2 else "%s <%d>" % [base, counter[key]], "base": base, "key": key})
	return out


# --- the state slot (section 5) --------------------------------------------------------------------------------------------------------------------------

static func state_of(node: Dictionary, unsaved: Array) -> String:
	if str(node.get("kind", "")) == "missing":
		return "missing"
	if bool(node.get("cycle", false)):
		return "cycle"
	if bool(node.get("pending", false)) and not (node.get("constraint") is Dictionary):
		return "pending" # (a Float done here: what the part is now is not known until the next status answer; never show a guess)
	var c = node.get("constraint")
	var cs := ""
	if c is Dictionary:
		cs = str(c.get("status", ""))
		if int(c.get("broken_mates", 0)) > 0:
			return "broken"
		if cs == "over_constrained":
			return "near" if int(c.get("near_mates", 0)) > 0 else "over_constrained"
	var resolved = node.get("resolved_part_id")
	if resolved != null and unsaved.has(str(resolved)):
		return "unsaved"
	if cs == "under_constrained":
		return "under_constrained"
	if cs == "fixed" or (not (c is Dictionary) and bool(node.get("fixed", false))):
		return "fixed"
	if cs == "fully_constrained":
		return "fully_constrained"
	return "none"


static func state_rank(state: String) -> int:
	var i := STATES.find(state)
	return STATES.size() if i < 0 else i


static func state_icon_for(state: String) -> String:
	match state:
		"missing", "cycle", "broken", "over_constrained", "near":
			return "warning"
		"under_constrained":
			return "lock_open"
		"fixed":
			return "pin"
		"fully_constrained":
			return "lock"
	return "" # unsaved has no icon here: its row says "unsaved"


static func state_level(state: String) -> String:
	## How loudly a state is drawn: "error" (red), "warning" (amber), or "".
	match state:
		"missing", "cycle", "broken", "over_constrained":
			return "error"
		"near":
			return "warning"
	return ""


static func state_hint_for(state: String, dof: int = -1) -> String:
	match state:
		"missing":
			return "missing file"
		"cycle":
			return "placed inside itself"
		"broken":
			return "broken mate"
		"over_constrained":
			return "over-constrained"
		"near":
			return "mate nearly met"
		"unsaved":
			return "unsaved"
		"under_constrained":
			return "under-constrained" + (" (%d DOF)" % dof if dof >= 0 else "")
		"fixed":
			return "fixed"
		"fully_constrained":
			return "fully constrained"
		"pending":
			return "updating"
	return ""


static func state_hint_short(state: String, dof: int = -1) -> String:
	## The row's own hint: a few characters, so it never pushes the name out of a 480 px panel (the icon and colour say the rest). The full words are state_hint_for(),
	## shown in the bottom bar when the row is selected.
	match state:
		"missing":
			return "missing"
		"cycle":
			return "loop"
		"broken":
			return "broken"
		"over_constrained":
			return "over"
		"near":
			return "near"
		"unsaved":
			return "unsaved"
		"under_constrained":
			return "under" + (" %d" % dof if dof >= 0 else "")
		"fixed":
			return "fixed"
		"fully_constrained":
			return "full"
		"pending":
			return "updating"
	return ""


# --- problem counts and bubbles (section 6) -------------------------------------------------------------------------------------------------------------

static func _n(value) -> int:
	return 0 if value == null else int(value)


static func unsaved_below(node: Dictionary, unsaved: Array) -> int:
	## Rows below `node` (not suppressed, not under a suppressed row, not missing) whose Part is unsaved.
	var count := 0
	for child in children_of(node):
		if bool(child.get("suppressed", false)):
			continue
		count += _unsaved_self(child, unsaved) + unsaved_below(child, unsaved)
	return count


static func _unsaved_self(node: Dictionary, unsaved: Array) -> int:
	var resolved = node.get("resolved_part_id")
	return 1 if str(node.get("kind", "")) != "missing" and resolved != null and unsaved.has(str(resolved)) else 0


static func bubble_from(error: int, warning: int, unsaved: int):
	if error > 0:
		return {"level": "error", "count": error}
	if warning > 0:
		return {"level": "warning", "count": warning}
	if unsaved > 0:
		return {"level": "unsaved", "count": unsaved}
	return null


static func _collapsed_numbers(node: Dictionary, unsaved: Array) -> Array:
	## [error, warning, unsaved] of a collapsed occurrence: its roll-up plus the unsaved rows below.
	var p = node.get("problems")
	var e := 0
	var w := 0
	if p is Dictionary:
		e = _n(p.get("missing")) + _n(p.get("cycles")) + _n(p.get("broken")) + _n(p.get("over_constrained"))
		w = _n(p.get("near"))
	return [e, w, unsaved_below(node, unsaved)]


static func occurrence_bubble(node: Dictionary, is_open: bool, unsaved: Array, folder_listed: bool = false):
	## Spec 6 / 14: an open row whose Mates folder is listed shows no bubble (the folder carries its level's mates); an open row without the folder keeps its own level's.
	if is_open:
		if folder_listed:
			return null
		var m = node.get("mates")
		return bubble_from(_n(m.get("broken")), _n(m.get("near")), 0) if m is Dictionary else null
	var nums := _collapsed_numbers(node, unsaved)
	return bubble_from(nums[0], nums[1], nums[2])


static func group_bubble(members: Array, unsaved: Array):
	## A collapsed group: every unsuppressed member's own row plus what is below it.
	var e := 0
	var w := 0
	var u := 0
	for m in members:
		if bool(m.get("suppressed", false)):
			continue
		var st := state_of(m, unsaved)
		if st == "missing" or st == "cycle" or st == "over_constrained":
			e += 1
		u += _unsaved_self(m, unsaved)
		var nums := _collapsed_numbers(m, unsaved)
		e += nums[0]
		w += nums[1]
		u += nums[2]
	return bubble_from(e, w, u)


static func folder_bubble(mates):
	return bubble_from(_n(mates.get("broken")), _n(mates.get("near")), 0) if mates is Dictionary else null


# --- groups (section 4) -----------------------------------------------------------------------------------------------------------------------------------

static func plan_level(siblings: Array, grouping: bool) -> Array:
	## The entries of one level, in order, without user folders: {"group": false, "index": i, "names"} for an occurrence row, {"group": true, "members": [i...], "base": ..., "names"} for a group row.
	var names := sibling_names(siblings)
	var all: Array = []
	for i in siblings.size():
		all.append(i)
	return _plan_items(names, all, grouping)


static func _plan_items(names: Array, indices: Array, grouping: bool) -> Array:
	## Section 4 over some of a level's children (`indices`, in sibling order); `names` are the whole level's (section 3: numbers count every sibling, whatever folder it is in).
	var by_key := {}
	for i in indices:
		var k: String = names[i]["key"]
		if k != "":
			if not by_key.has(k):
				by_key[k] = []
			(by_key[k] as Array).append(i)
	var out: Array = []
	for i in indices:
		var k: String = names[i]["key"]
		if grouping and k != "" and (by_key[k] as Array).size() >= GROUP_MIN:
			if (by_key[k] as Array)[0] == i:
				out.append({"group": true, "members": by_key[k], "base": names[i]["base"], "names": names})
			continue
		out.append({"group": false, "index": i, "names": names})
	return out


static func user_folder_key(owner_key: String, folder_id: String) -> String:
	## Spec 15 (version 5): the level's row key, `#folder:` and the folder's id (the root's `#folder:<id>`).
	return owner_key + "#folder:" + folder_id


static func node_folders(node: Dictionary) -> Array:
	## A node's user folders as an Array of Dictionaries: the field missing, null or anything else is none.
	var f = node.get("folders")
	var out: Array = []
	if f is Array:
		for x in f:
			if x is Dictionary:
				out.append(x)
	return out


static func node_at(response: Dictionary, path: Array) -> Dictionary:
	## The answer's node at an occurrence path ([] = the root); {} when there is none.
	var node: Dictionary = response
	for id in path:
		var next := {}
		for c in children_of(node):
			if str(c.get("occurrence_id", "")) == str(id):
				next = c
				break
		if next.is_empty():
			return {}
		node = next
	return node


static func folder_of(node: Dictionary, occurrence_id: String) -> Dictionary:
	## The user folder of a level (the node's `folders`) holding this occurrence, or {} (spec 15: an occurrence is in at most one).
	for f in node_folders(node):
		var ids = f.get("occurrence_ids")
		if ids is Array and (ids as Array).any(func(x): return str(x) == occurrence_id):
			return f
	return {}


static func folder_members(node: Dictionary) -> Array:
	## [{"folder": <the answer's folder>, "members": [child indices in sibling order]}] per user folder, in the folder order (spec 15). An id that names none of the listed children is
	## skipped (a node cap can leave members out); an occurrence the answer lists in two folders is in the first only.
	var children := children_of(node)
	var index_by_id := {}
	for i in children.size():
		var id := str((children[i] as Dictionary).get("occurrence_id", ""))
		if not index_by_id.has(id):
			index_by_id[id] = i
	var taken := {}
	var out: Array = []
	for f in node_folders(node):
		var members: Array = []
		var ids = f.get("occurrence_ids")
		for oid in (ids if ids is Array else []):
			var i = index_by_id.get(str(oid))
			if i != null and not taken.has(i):
				taken[i] = true
				members.append(i)
		members.sort()
		out.append({"folder": f, "members": members})
	return out


static func level_plan(node: Dictionary, grouping: bool) -> Array:
	## Sections 4 and 15: one level's entries in order. The loose children (not in a user folder) are grouped among themselves; a user folder is {"group": false, "folder": true, "def": <the
	## answer's folder>, "members": [indices], "items": [entries grouped among themselves], "names"}, placed where its first member is in sibling order (as a group is); folders with no
	## member come last, in the folder order. A group never spans a folder's edge.
	var children := children_of(node)
	var names := sibling_names(children)
	var folders := folder_members(node)
	var in_folder := {}
	for f in folders:
		for i in f["members"]:
			in_folder[i] = true
	var loose: Array = []
	for i in children.size():
		if not in_folder.has(i):
			loose.append(i)
	var anchored: Array = []
	for e in _plan_items(names, loose, grouping):
		anchored.append([int((e["members"] as Array)[0]) if bool(e["group"]) else int(e["index"]), e])
	var empty: Array = []
	for f in folders:
		var e := {"group": false, "folder": true, "def": f["folder"], "members": f["members"], "items": _plan_items(names, f["members"], grouping), "names": names}
		if (f["members"] as Array).is_empty():
			empty.append(e)
		else:
			anchored.append([int((f["members"] as Array)[0]), e])
	anchored.sort_custom(func(a, b): return a[0] < b[0])
	var out: Array = anchored.map(func(p): return p[1])
	out.append_array(empty)
	return out


static func group_key(parent_key: String, first_occurrence_id: String) -> String:
	return ("" if parent_key == "" else parent_key + "/") + "#group:" + first_occurrence_id


static func node_key(path: Array) -> String:
	return path_key(path)


# --- visible rows (section 7) --------------------------------------------------------------------------------------------------------------------------------

static func visible_rows(response: Dictionary, open, grouping: bool, unsaved_part_ids: Array, features: Dictionary = {}, opts: Dictionary = {}) -> Array:
	## The flat list a client draws for a set of open row keys. Every row: key, kind, depth, label, state, bubble, expandable, open, count, path, hidden, suppressed.
	## `opts` is for the filter and the restore (spec 11 and 12): "listed" (a Dictionary of keys: only those rows are emitted), "all" (every row that can open is open) and
	## "trace" (a Dictionary the walk fills: key -> {"parent", "fixed"}); C8, "live" (spec 13: the live part's key, features, bodies, surfaces, curves and default planes); and, X11 (vectors v4),
	## "items" (spec 14: the mate and pattern items fetched per folder key; an open folder whose items are not given lists nothing) and "document_name" (spec 3: the root row's name).
	var open_set: Dictionary = open if open is Dictionary else {} # (a set: _is_open asks once per row)
	if open is Array:
		for k in open:
			open_set[k] = true
	var live = opts.get("live")
	var ctx := {"open": open_set, "all": bool(opts.get("all", false)), "listed": opts.get("listed"), "trace": opts.get("trace"), "grouping": grouping, "unsaved": unsaved_part_ids, "features": features, "items": opts.get("items", {}),
		"live": live if live is Dictionary and not (live as Dictionary).is_empty() else null}
	var rows: Array = []
	var root_unsaved := unsaved_part_ids.has(str(response.get("part_id", "")))
	_emit(ctx, rows, _row("", "root", 0, root_label(response, str(opts.get("document_name", ""))), "unsaved" if root_unsaved else "none", null, false, true, null, [], false, false), null, false)
	if live != null and not (live as Dictionary).is_empty() and str(live.get("key", "")) == "":
		_add_origin("", 1, ctx, live, rows) # (spec 13, version 4: the Origin folder is the live row's first child)
	_list_level(response, "", 1, ctx, rows)
	_add_level_folders(response, "", 1, ctx, rows)
	_add_tail("", 1, ctx, rows)
	return rows


static func _trim(text: String) -> String:
	## Python's str.strip(): the same whitespace as the query split (_is_space).
	var start := 0
	var end := text.length()
	while start < end and _is_space(text.unicode_at(start)):
		start += 1
	while end > start and _is_space(text.unicode_at(end - 1)):
		end -= 1
	return text.substr(start, end - start)


static func root_label(response: Dictionary, document_name: String = "") -> String:
	## Spec 3, "The root row's name" (version 4). `document_name` is passed only for a tree rooted at the document's root Part (never a room's tree). None (empty or only spaces): the
	## Part's name as it is. Else the document's name alone when the Part's name looks generated or is the same (trimmed, ignoring case), else "Rover (Part 1)" (version 6; versions 4 and 5 had "Rover <Part 1>").
	var part_name := str(response.get("part_name", ""))
	var doc := _trim(document_name)
	if doc == "":
		return part_name
	var part := _trim(part_name)
	if looks_generated(part) or part.to_lower() == doc.to_lower():
		return doc
	return "%s (%s)" % [doc, part]


static func _is_open(ctx: Dictionary, key: String) -> bool:
	return bool(ctx["all"]) or (ctx["open"] as Dictionary).has(key)


static func _emit(ctx: Dictionary, rows: Array, row: Dictionary, parent, fixed: bool, type_ = null) -> bool:
	## Appends a row unless a filter's `listed` set leaves it out; records its parent for the filter's walk back up. With a live part (spec 13) every row has a `type`: a
	## feature's own, else null.
	var listed = ctx["listed"]
	if listed != null and not (listed as Dictionary).has(row["key"]):
		return false
	if ctx["live"] != null:
		row["type"] = type_
	rows.append(row)
	if ctx["trace"] != null:
		(ctx["trace"] as Dictionary)[row["key"]] = {"parent": parent, "fixed": fixed}
	return true


static func _row(key: String, kind: String, depth: int, label: String, state: String, bubble, expandable: bool, is_open: bool, count, path, hidden: bool, suppressed: bool) -> Dictionary:
	return {"key": key, "kind": kind, "depth": depth, "label": label, "state": state, "bubble": bubble, "expandable": expandable, "open": is_open, "count": count, "path": path, "hidden": hidden, "suppressed": suppressed}


static func feature_rows(raw: Array) -> Array:
	## C9 (spec section 7): the backend's `GET /parts/{id}/features` rows (build order) as the `[{id, label, type}]` section 7 takes per owning row's key, labelled by the
	## client's feature naming (BuildTree.names: "Sketch 1", "Extrude 1"). A row with no id is left out (it could not be told apart).
	var names: Array = BuildTree.names(raw)
	var out: Array = []
	for i in raw.size():
		if not (raw[i] is Dictionary) or str(raw[i].get("id", "")) == "":
			continue
		out.append({"id": str(raw[i]["id"]), "label": str(names[i]), "type": str(raw[i].get("type", ""))})
	return out


static func _add_features(owner_key: String, depth: int, ctx: Dictionary, rows: Array) -> void:
	for f in (ctx["features"] as Dictionary).get(owner_key, []):
		_emit(ctx, rows, _row("%s#feature:%s" % [owner_key, str(f["id"])], "feature", depth, str(f["label"]), "none", null, false, false, null, null, false, false), owner_key, false)


static func children_of(node: Dictionary) -> Array:
	## A node's children as an Array: the field missing, null or anything else is no children (one place for it: every walk of a response goes through here).
	var c = node.get("children")
	return c if c is Array else []


static func node_expandable(node: Dictionary) -> bool:
	return str(node.get("kind", "")) != "missing" and (not children_of(node).is_empty() or _n(node.get("feature_count")) > 0 or not node_folders(node).is_empty()) # (version 5: a level the node cap cut still opens onto its folders)


static func _occurrence_row(node: Dictionary, label: String, depth: int, ctx: Dictionary) -> Dictionary:
	var key := node_key(node["path"])
	var expandable := node_expandable(node)
	var live = ctx["live"]
	if not expandable and has_origin(node, key, ctx):
		expandable = true # (spec 13: the live row always opens: its Origin folder is always there; version 6: so does every part row, a new component with no features included)
	var is_open := expandable and _is_open(ctx, key)
	var bubble = occurrence_bubble(node, is_open, ctx["unsaved"], is_open and _mates_folder_listed(node, key, ctx)) if expandable else null
	return _row(key, str(node.get("kind", "part")), depth, label, state_of(node, ctx["unsaved"]), bubble, expandable, is_open, null, node["path"], bool(node.get("hidden", false)), bool(node.get("suppressed", false)))


static func has_origin(node: Dictionary, key: String, ctx: Dictionary) -> bool:
	## Whether an occurrence row lists an Origin folder first when open (spec 13, version 6): every `part` row, live or not, and the live row (unless missing). An assembly row only while it is the live one.
	var live = ctx["live"]
	return str(node.get("kind", "")) == "part" or (live != null and key == str(live["key"]) and str(node.get("kind", "")) != "missing")


static func _members_state(members: Array, unsaved: Array) -> String:
	## A group's or user folder's state: its worst unsuppressed member (all suppressed: its worst; none: "none").
	var live := members.filter(func(m): return not bool(m.get("suppressed", false)))
	var pool: Array = live if not live.is_empty() else members
	var state := "none"
	for m in pool:
		var st := state_of(m, unsaved)
		if state_rank(st) < state_rank(state):
			state = st
	return state


static func _list_level(node: Dictionary, owner_key: String, depth: int, ctx: Dictionary, rows: Array) -> void:
	_list_entries(level_plan(node, bool(ctx["grouping"])), children_of(node), owner_key, owner_key, depth, ctx, rows)


static func _list_entries(entries: Array, siblings: Array, owner_key: String, parent: String, depth: int, ctx: Dictionary, rows: Array) -> void:
	## `owner_key` is the level's row key (the keys of groups and user folders are built from it); `parent` is the row the entries are listed under (the level's own, or a user folder's).
	var unsaved: Array = ctx["unsaved"]
	for entry in entries:
		var names: Array = entry["names"]
		if entry.has("folder"):
			_list_user_folder(entry, siblings, owner_key, depth, ctx, rows)
			continue
		if not bool(entry["group"]):
			_list_node(siblings[entry["index"]], names[entry["index"]]["label"], depth, parent, ctx, rows)
			continue
		var idx: Array = entry["members"]
		var members: Array = idx.map(func(i): return siblings[i])
		var gkey := group_key(owner_key, str(members[0]["occurrence_id"])) # (also inside a user folder: its first member is in one folder only)
		var is_open := _is_open(ctx, gkey)
		var all_hidden := members.all(func(m): return bool(m.get("hidden", false)))
		var all_suppressed := members.all(func(m): return bool(m.get("suppressed", false)))
		var shown := _emit(ctx, rows, _row(gkey, "group", depth, "%s x%d" % [entry["base"], members.size()], _members_state(members, unsaved), null if is_open else group_bubble(members, unsaved), true, is_open, members.size(), null, all_hidden, all_suppressed), parent, false)
		if shown and is_open:
			for i in idx:
				_list_node(siblings[i], names[i]["label"], depth + 1, gkey, ctx, rows)


static func _list_user_folder(entry: Dictionary, siblings: Array, owner_key: String, depth: int, ctx: Dictionary, rows: Array) -> void:
	## Spec 15: a user folder at the depth of its level's children; open, its members (grouped among themselves) at depth + 1. State, hidden, suppressed and the collapsed bubble as a
	## group row's; it can open when it has members.
	var members: Array = (entry["members"] as Array).map(func(i): return siblings[i])
	var key := user_folder_key(owner_key, str((entry["def"] as Dictionary).get("id", "")))
	var expandable := not members.is_empty()
	var is_open := expandable and _is_open(ctx, key)
	var unsaved: Array = ctx["unsaved"]
	var shown := _emit(ctx, rows, _row(key, "folder", depth, str((entry["def"] as Dictionary).get("name", "")), _members_state(members, unsaved), null if is_open else group_bubble(members, unsaved), expandable, is_open, members.size(), null,
		expandable and members.all(func(m): return bool(m.get("hidden", false))), expandable and members.all(func(m): return bool(m.get("suppressed", false)))), owner_key, false)
	if shown and is_open:
		_list_entries(entry["items"], siblings, owner_key, key, depth + 1, ctx, rows)


static func _list_node(node: Dictionary, label: String, depth: int, parent_key: String, ctx: Dictionary, rows: Array) -> void:
	var row := _occurrence_row(node, label, depth, ctx)
	var shown := _emit(ctx, rows, row, parent_key, bool(node.get("fixed", false)))
	if shown and bool(row["open"]):
		var key := str(row["key"])
		if has_origin(node, key, ctx):
			_add_origin(key, depth + 1, ctx, ctx["live"], rows) # (spec 13, version 4: the live row's first child, above the child occurrences; version 6: every open part row's)
		_list_level(node, key, depth + 1, ctx, rows)
		_add_level_folders(node, key, depth + 1, ctx, rows)
		_add_tail(key, depth + 1, ctx, rows)


# --- a folder per assembly level (spec section 14, X11) ------------------------------------------------------------------------------------------------------

const ITEM_STATES := ["lost", "held", "broken", "near", "suppressed", "none"] ## the item state slot, most severe first
const MATE_TYPE_LABELS := {"coincident": "Coincident", "concentric": "Concentric", "parallel": "Parallel", "distance": "Distance", "angle": "Angle", "gear": "Gear", "rack_pinion": "Rack and pinion",
	"screw": "Screw", "limit_distance": "Limit distance", "limit_angle": "Limit angle"}
const PATTERN_TYPE_LABELS := {"linear": "Linear", "circular": "Circular"}


static func _mates_folder_listed(node: Dictionary, key: String, ctx: Dictionary) -> bool:
	## Whether an open row's Mates folder is listed: its level has mates and no filter leaves the folder out (spec 14's bubble rule).
	var mates = node.get("mates")
	if not (mates is Dictionary) or _n(mates.get("count")) <= 0:
		return false
	var listed = ctx["listed"]
	return listed == null or (listed as Dictionary).has(key + "#mates")


static func item_state(item: Dictionary) -> String:
	## One state for a mate or pattern item row, most severe first (ITEM_STATES): a lost mate, a held one (amber even when its listing says broken), broken, near, suppressed.
	if bool(item.get("lost", false)):
		return "lost"
	if bool(item.get("held", false)):
		return "held"
	var status := str(item.get("status", "ok")) if item.get("status") != null else "ok"
	if status == "broken":
		return "broken"
	if status == "near":
		return "near"
	return "suppressed" if bool(item.get("suppressed", false)) else "none"


static func _add_level_folders(node: Dictionary, owner_key: String, depth: int, ctx: Dictionary, rows: Array) -> void:
	## Under an open assembly row (or the root), after its children: its Mates folder, then its Patterns folder, each with the items the client fetched when it is open.
	for def in [["mates", "mates_folder", "mate", "Mates"], ["patterns", "patterns_folder", "pattern", "Patterns"]]:
		var counts = node.get(def[0])
		if not (counts is Dictionary) or _n(counts.get("count")) <= 0:
			continue
		var fkey := "%s#%s" % [owner_key, def[0]]
		var opened := _is_open(ctx, fkey)
		var bubble = folder_bubble(counts) if def[0] == "mates" else null
		if not _emit(ctx, rows, _row(fkey, str(def[1]), depth, str(def[3]), "none", bubble, true, opened, _n(counts.get("count")), null, false, false), owner_key, false) or not opened:
			continue
		for item in (ctx["items"] as Dictionary).get(fkey, []):
			_emit(ctx, rows, _row("%s#item:%s" % [fkey, str(item["id"])], str(def[2]), depth + 1, str(item["label"]), item_state(item), null, false, false, null, null, false, bool(item.get("suppressed", false))), fkey, false)


static func mate_names(mates: Array) -> Array:
	## Spec 14: one level's `/mates` entries, in the listing's order -> their labels. A Symmetric mate (exactly two references, the first a mid-plane, the second not) is "Symmetric N", any
	## other mate with a mid-plane reference "Width N", the rest the type's label and N: the count, up to and including this one, of the mates named the same way.
	var out: Array = []
	for i in mates.size():
		var m: Dictionary = mates[i]
		var n := 0
		var label := ""
		if _is_symmetric(m):
			label = "Symmetric"
			for j in i + 1:
				n += 1 if _is_symmetric(mates[j]) else 0
		elif _is_width(m):
			label = "Width"
			for j in i + 1:
				n += 1 if _is_width(mates[j]) else 0
		else:
			label = str(MATE_TYPE_LABELS.get(str(m.get("type", "")), str(m.get("type", ""))))
			for j in i + 1:
				n += 1 if str(mates[j].get("type", "")) == str(m.get("type", "")) and not _is_width(mates[j]) and not _is_symmetric(mates[j]) else 0
		out.append("%s %d" % [label, n])
	return out


static func _midplane(ref) -> bool:
	return ref is Dictionary and ref.get("midplane") != null


static func _is_symmetric(mate: Dictionary) -> bool:
	var refs = mate.get("references")
	return refs is Array and refs.size() == 2 and _midplane(refs[0]) and not _midplane(refs[1])


static func _is_width(mate: Dictionary) -> bool:
	var refs = mate.get("references")
	return refs is Array and refs.any(func(r): return _midplane(r)) and not _is_symmetric(mate)


static func pattern_names(patterns: Array) -> Array:
	## Spec 14: one level's `/component-patterns` entries -> "Linear 1", "Circular 1", "Linear 2": the type's label (another type as written) and its count so far.
	var out: Array = []
	for i in patterns.size():
		var type_ := str(patterns[i].get("pattern_type", ""))
		var n := 0
		for j in i + 1:
			n += 1 if str(patterns[j].get("pattern_type", "")) == type_ else 0
		out.append("%s %d" % [str(PATTERN_TYPE_LABELS.get(type_, type_)), n])
	return out


# --- the live part (spec section 13, C8) --------------------------------------------------------------------------------------------------------------------

const FEATURE_STATES := ["lost_reference", "moved_reference", "pending_detail", "rolled_back", "hidden", "none"] ## section 13's state slot, most severe first
## Version 7 (docs/origin-scope.md section 6): the Origin folder lists seven items, in this order: the origin point, the three axes, the three default planes. [id, kind, label, key part]
const ORIGIN_ITEMS := [["origin", "origin_point", "Origin point", "point:origin"], ["x", "origin_axis", "X axis", "axis:x"], ["y", "origin_axis", "Y axis", "axis:y"],
	["z", "origin_axis", "Z axis", "axis:z"], ["xy", "default_plane", "XY plane", "plane:xy"], ["xz", "default_plane", "XZ plane", "plane:xz"], ["yz", "default_plane", "YZ plane", "plane:yz"]]
const LIVE_FOLDERS := [["bodies", "Bodies", "body"], ["planes", "Planes", ""], ["surfaces", "Surfaces", "surface"], ["curves", "Curves", "curve"]] ## [name, label, the item kind] (Origin is first and apart: _add_origin)


static func feature_state(f: Dictionary) -> String:
	## The one state a live feature row shows (spec 13): the reason a reference is lost (a string; null = not lost) first, then the amber moved reference, the pending marker,
	## rolled back, hidden, else none.
	if f.get("lost_reference") != null:
		return "lost_reference"
	if bool(f.get("moved_reference", false)):
		return "moved_reference"
	if bool(f.get("pending_detail", false)):
		return "pending_detail"
	if bool(f.get("rolled_back", false)):
		return "rolled_back"
	if bool(f.get("hidden", false)):
		return "hidden"
	return "none"


static func rollback_key(owner_key: String) -> String:
	## The live part's rollback bar (spec 13, version 5): `K#rollback`.
	return owner_key + "#rollback"


static func plane_feature_key(owner_key: String, feature_id: String) -> String:
	## A plane feature in the Planes folder is always `K#plane:feature:<id>`, so it never shares a key with a default plane (`K#plane:xy`).
	return "%s#plane:feature:%s" % [owner_key, feature_id]


static func _add_tail(owner_key: String, depth: int, ctx: Dictionary, rows: Array) -> void:
	## What an open row lists last: the live part's folders and features (spec 13) when this is the live row, else the features the client fetched (spec 7).
	var live = ctx["live"]
	if live != null and owner_key == str(live["key"]):
		_add_live(owner_key, depth, ctx, live, rows)
	else:
		_add_features(owner_key, depth, ctx, rows)


static func _add_origin(owner_key: String, depth: int, ctx: Dictionary, live, rows: Array) -> void:
	## Spec 13, version 4: the Origin folder, always listed, the live row's FIRST child (above its child occurrences). Version 7: it holds seven items, the origin point, the three
	## axes and the three default planes (ORIGIN_ITEMS). The Planes folder keeps only the plane features. Version 6: every open part row has one (`live` is then the live part's
	## inputs or null); away from the live part its items are read-only (never hidden, state "none").
	var fkey := "%s#origin" % owner_key
	var opened := _is_open(ctx, fkey)
	if not _emit(ctx, rows, _row(fkey, "origin_folder", depth, "Origin", "none", null, true, opened, ORIGIN_ITEMS.size(), null, false, false), owner_key, false) or not opened:
		return
	var hidden: Dictionary = live.get("origin_items_hidden", {}) if live != null and owner_key == str(live["key"]) else {}
	for item in ORIGIN_ITEMS:
		var h := bool(hidden.get(item[0], false))
		_emit(ctx, rows, _row("%s#%s" % [owner_key, item[3]], str(item[1]), depth + 1, str(item[2]), "hidden" if h else "none", null, false, false, null, null, h, false), fkey, false)


static func _add_live(owner_key: String, depth: int, ctx: Dictionary, live: Dictionary, rows: Array) -> void:
	var feats: Array = live.get("features", [])
	var contents := {"bodies": live.get("bodies", []), "surfaces": live.get("surfaces", []), "curves": live.get("curves", [])}
	for def in LIVE_FOLDERS:
		var name: String = def[0]
		var plane_features: Array = feats.filter(func(f): return str(f.get("type", "")) == "create_plane")
		var count: int = plane_features.size() if name == "planes" else (contents[name] as Array).size()
		if count == 0:
			continue # (version 4: Planes is shown only when there are plane features, like Bodies)
		var fkey := "%s#%s" % [owner_key, name]
		var opened := _is_open(ctx, fkey)
		if not _emit(ctx, rows, _row(fkey, "%s_folder" % name, depth, str(def[1]), "none", null, true, opened, count, null, false, false), owner_key, false) or not opened:
			continue
		if name == "planes":
			for f in plane_features:
				_emit(ctx, rows, _row(plane_feature_key(owner_key, str(f["id"])), "feature", depth + 1, str(f["label"]), feature_state(f), null, false, false, null, null, bool(f.get("hidden", false)), false), fkey, false, f.get("type"))
		else:
			for item in contents[name]:
				var h := bool(item.get("hidden", false))
				_emit(ctx, rows, _row("%s#%s:%s" % [owner_key, def[2], str(item["id"])], str(def[2]), depth + 1, str(item["label"]), "hidden" if h else "none", null, false, false, null, null, h, false), fkey, false)
	# The rollback bar (spec 13, version 5): whenever the part has a feature, directly before the first rolled-back feature, else after the last; never while a filter is on (`listed`).
	var bar_at := feats.size()
	for i in feats.size():
		if bool(feats[i].get("rolled_back", false)):
			bar_at = i
			break
	for i in feats.size() + 1:
		if i == bar_at and not feats.is_empty() and ctx["listed"] == null:
			_emit(ctx, rows, _row(rollback_key(owner_key), "rollback_bar", depth, "Rollback", "none", null, false, false, null, null, false, false), owner_key, false)
		if i < feats.size():
			var f: Dictionary = feats[i]
			_emit(ctx, rows, _row("%s#feature:%s" % [owner_key, str(f["id"])], "feature", depth, str(f["label"]), feature_state(f), null, false, false, null, null, bool(f.get("hidden", false)), false), owner_key, false, f.get("type"))



# --- the BUILD tab's bottom bar (C8) -----------------------------------------------------------------------------------------------------------------------

const OLD_BACKEND_WHY := "this backend is older than DIDSA-CAD 2026-10-03 and ignores it"


static func _act(id: String, label: String, enabled: bool = true, why: String = "") -> Dictionary:
	return {"id": id, "label": label, "enabled": enabled, "why": "" if enabled else why}


static func build_actions(row: Dictionary, ctx: Dictionary) -> Array:
	## The bar's actions for one row of the live part (spec 13), [{id, label, enabled, why}] in the order they show; `why` says why a greyed one is (the bar's hint).
	## `row` is the spec's row (kind, hidden, ...). `ctx`: filters_ok (the backend can hide and roll back), can_edit, fixable (a flagged reference can be re-picked), lines ("" |
	## "on" | "off": a finished sketch's lines while curves are being picked), last (the feature is the part's last one), rolled_here (the part is rolled back to this
	## feature), armed (a Delete is waiting for its second press), category ("all" | "some" | "none": how much of a folder's kind is visible; "" = nothing of the kind to
	## hide), can_rename, has_sketches, any_visible.
	var filters_ok := bool(ctx.get("filters_ok", true))
	var hidden := bool(row.get("hidden", false))
	var out: Array = []
	match str(row.get("kind", "")):
		"feature":
			out.append(_act("edit", "Edit", bool(ctx.get("can_edit", false)), "nothing about it can be changed here"))
			if bool(ctx.get("fixable", false)):
				out.append(_act("fix", "Fix"))
			if str(ctx.get("lines", "")) != "":
				out.append(_act("lines", "Lines: on" if str(ctx["lines"]) == "on" else "Lines: off"))
			out.append(_act("hide", "Show" if hidden else "Hide", filters_ok, OLD_BACKEND_WHY))
			var rolled_here := bool(ctx.get("rolled_here", false))
			var can_roll := rolled_here or not bool(ctx.get("last", false))
			out.append(_act("rollback", "Roll forward" if rolled_here else "Roll back", filters_ok and can_roll, OLD_BACKEND_WHY if not filters_ok else "nothing is built after it"))
			out.append(_act("delete", "Sure?" if bool(ctx.get("armed", false)) else "Delete"))
		"body", "surface", "curve":
			out.append(_act("hide", "Show" if hidden else "Hide", filters_ok, OLD_BACKEND_WHY)) # (it hides the feature that made it)
		"origin_point", "origin_axis", "default_plane":
			out.append(_act("hide", "Show" if hidden else "Hide")) # (VR's two switches: "Origin, axes" shows the point and the axes together, "Ref. planes" the three planes)
		"rollback_bar":
			out.append(_act("roll_forward", "Roll forward", filters_ok and bool(ctx.get("rolled", false)), OLD_BACKEND_WHY if not filters_ok else "nothing is rolled back")) # (D9: Roll back to here is on a feature's bar; there is no drag in VR)
		"origin_folder", "bodies_folder", "planes_folder", "surfaces_folder", "curves_folder":
			var category := str(ctx.get("category", ""))
			out.append(_act("hide", "Hide" if category == "all" else "Show", filters_ok and category != "", OLD_BACKEND_WHY if not filters_ok else "nothing of the kind to show or hide"))
		"root":
			out.append(_act("rename", "Rename", bool(ctx.get("can_rename", false)), "the part is not saved to the document yet"))
			if bool(ctx.get("has_sketches", false)):
				out.append(_act("sketches", "Show sketches" if str(ctx.get("sketches", "all")) != "all" else "Hide sketches", filters_ok, OLD_BACKEND_WHY))
			out.append(_act("hide_all", "Hide all" if bool(ctx.get("any_visible", true)) else "Show all"))
	return out


# --- room context (B8) ---------------------------------------------------------------------------------------------------------------------------------------

static func room_keys(response: Dictionary, part_ids: Array, open: Dictionary, grouping: bool, all: bool = false) -> Dictionary:
	## The keys (an occurrence's path key, a group's key) of the rows inside an open room: a placement of one of the rooms' Parts, and everything below it (rooms are per
	## Part, so every placement of that Part is inside). Walks only the open rows (every row with `all`, which a filter lists whatever is open). "" in the result: the root
	## Part is itself a room's, so every row is inside.
	var out := {}
	if part_ids.is_empty():
		return out
	if part_ids.has(str(response.get("part_id", ""))):
		out[""] = true
		return out
	_room_level(response, "", false, part_ids, open, grouping, all, out)
	return out


static func _room_level(node: Dictionary, owner_key: String, parent_inside: bool, part_ids: Array, open: Dictionary, grouping: bool, all: bool, out: Dictionary) -> void:
	var siblings := children_of(node)
	for entry in level_plan(node, grouping):
		if entry.has("folder"):
			var fkey := user_folder_key(owner_key, str((entry["def"] as Dictionary).get("id", "")))
			var fmembers: Array = (entry["members"] as Array).map(func(i): return siblings[i])
			if parent_inside or fmembers.any(func(m): return _is_room_node(m, part_ids)):
				out[fkey] = true # (lit when one of its members is the room's Part, as a group is)
			if all or open.has(fkey):
				_room_entries(entry["items"], siblings, owner_key, parent_inside, part_ids, open, grouping, all, out)
			continue
		_room_entries([entry], siblings, owner_key, parent_inside, part_ids, open, grouping, all, out)


static func _room_entries(entries: Array, siblings: Array, owner_key: String, parent_inside: bool, part_ids: Array, open: Dictionary, grouping: bool, all: bool, out: Dictionary) -> void:
	for entry in entries:
		if not bool(entry["group"]):
			_room_node(siblings[entry["index"]], parent_inside, part_ids, open, grouping, all, out)
			continue
		var members: Array = (entry["members"] as Array).map(func(i): return siblings[i])
		var gkey := group_key(owner_key, str(members[0]["occurrence_id"]))
		var group_inside := parent_inside or members.any(func(m): return part_ids.has(str(m.get("resolved_part_id", ""))))
		if group_inside:
			out[gkey] = true
		if all or open.has(gkey):
			for m in members: # (judged one by one: the group row is lit when any member is, so the way to it shows; a member that is not the room's Part is outside)
				_room_node(m, parent_inside, part_ids, open, grouping, all, out)


static func _room_node(node: Dictionary, parent_inside: bool, part_ids: Array, open: Dictionary, grouping: bool, all: bool, out: Dictionary) -> void:
	var resolved = node.get("resolved_part_id")
	var inside := parent_inside or (resolved != null and part_ids.has(str(resolved)))
	var key := node_key(node["path"])
	if inside:
		out[key] = true
	if all or open.has(key):
		_room_level(node, key, inside, part_ids, open, grouping, all, out)


static func room_way_keys(response: Dictionary, part_ids: Array, grouping: bool) -> Dictionary:
	## B8.1: the keys of the rows (and groups, and user folders) that are not inside an open room but have a placement of the room's Part somewhere below them, open or not: the way to the
	## room. The walk covers every node of the answer (a closed row's subtree is the very thing it has to say something about). "" is the root.
	var out := {}
	if part_ids.is_empty() or part_ids.has(str(response.get("part_id", ""))):
		return out # (no room, or the root Part is itself a room's: every row is inside)
	if _way_level(response, "", part_ids, grouping, out):
		out[""] = true
	return out


static func _way_level(node: Dictionary, owner_key: String, part_ids: Array, grouping: bool, out: Dictionary) -> bool:
	## Whether any child is a placement of a room's Part or holds one below it. Rows inside (a placement of the Part) are not marked: they are "inside", not "the way".
	var siblings := children_of(node)
	var any := false
	for entry in level_plan(node, grouping):
		if entry.has("folder"):
			var got := _way_entries(entry["items"], siblings, owner_key, part_ids, grouping, out)
			if got["has"] and not got["is"]:
				out[user_folder_key(owner_key, str((entry["def"] as Dictionary).get("id", "")))] = true
			any = any or got["has"]
			continue
		any = _way_entries([entry], siblings, owner_key, part_ids, grouping, out)["has"] or any
	return any


static func _way_entries(entries: Array, siblings: Array, owner_key: String, part_ids: Array, grouping: bool, out: Dictionary) -> Dictionary:
	## {"has": some entry holds the room's Part (or is it), "is": some entry is it}.
	var has_any := false
	var is_any := false
	for entry in entries:
		if not bool(entry["group"]):
			var n: Dictionary = siblings[entry["index"]]
			has_any = _way_node(n, part_ids, grouping, out) or has_any
			is_any = is_any or _is_room_node(n, part_ids)
			continue
		var members: Array = (entry["members"] as Array).map(func(i): return siblings[i])
		var member_has := false
		var member_is := false
		for m in members:
			member_has = _way_node(m, part_ids, grouping, out) or member_has
			member_is = member_is or _is_room_node(m, part_ids)
		if member_has and not member_is:
			out[group_key(owner_key, str(members[0]["occurrence_id"]))] = true # (a group with a member that is the room's Part is "inside" already: room_keys)
		has_any = has_any or member_has
		is_any = is_any or member_is
	return {"has": has_any, "is": is_any}


static func _way_node(node: Dictionary, part_ids: Array, grouping: bool, out: Dictionary) -> bool:
	var key := node_key(node["path"])
	if _is_room_node(node, part_ids):
		return true # (inside: what is below it is inside too, and none of it is "the way")
	var below := _way_level(node, key, part_ids, grouping, out)
	if below:
		out[key] = true
	return below


static func _is_room_node(node: Dictionary, part_ids: Array) -> bool:
	var resolved = node.get("resolved_part_id")
	return resolved != null and part_ids.has(str(resolved))


# --- reveal (section 8) ----------------------------------------------------------------------------------------------------------------------------------------

static func reveal_keys(response: Dictionary, path: Array, grouping: bool) -> Array:
	## The keys to open so the row at `path` is listed: for each level, the user folder the node sits in (spec 15, version 5), the group inside it or among the loose children (when grouping
	## puts that node in one), and then the ancestor.
	var keys: Array = []
	var level: Dictionary = response
	for i in path.size():
		var siblings: Array = children_of(level)
		var node: Dictionary = {}
		var at := -1
		for j in siblings.size():
			if str(siblings[j].get("occurrence_id", "")) == str(path[i]):
				node = siblings[j]
				at = j
				break
		if node.is_empty():
			break
		var parent_key := node_key(path.slice(0, i))
		for entry in level_plan(level, grouping):
			var inner: Array = [entry]
			if entry.has("folder"):
				if not (entry["members"] as Array).has(at):
					continue
				keys.append(user_folder_key(parent_key, str((entry["def"] as Dictionary).get("id", ""))))
				inner = entry["items"]
			for sub in inner:
				if bool(sub["group"]) and (sub["members"] as Array).has(at):
					keys.append(group_key(parent_key, str(siblings[sub["members"][0]]["occurrence_id"])))
		if i < path.size() - 1:
			keys.append(node_key(path.slice(0, i + 1)))
		level = node
	return keys


# --- filter (section 11) ---------------------------------------------------------------------------------------------------------------------------------------

const ERROR_STATES := ["missing", "cycle", "broken", "over_constrained", "lost_reference", "lost"] ## the red states (lost_reference is the live part's, spec 13; lost and broken also an item's, spec 14)
const WARNING_STATES := ["near", "moved_reference", "held"] ## the amber states (held and near also an item's)
const FILTER_TOKENS := [":missing", ":errors", ":warnings", ":unsaved", ":fixed", ":hidden", ":suppressed", ":parts", ":assemblies", ":features", ":sketches", ":mates"]
const NON_MATCHING_KINDS := ["root", "group", "rollback_bar", "mates_folder", "patterns_folder", "origin_folder", "bodies_folder", "planes_folder", "surfaces_folder", "curves_folder"]


static func parse_query(query: String) -> Dictionary:
	## {"terms", "tokens", "unknown"}: lower case, in query order, each word once; a word starting with ":" is a token (spec 11).
	var terms: Array = []
	var tokens: Array = []
	var unknown: Array = []
	for word in _words(query):
		var bucket: Array = terms
		if word.begins_with(":"):
			bucket = tokens if FILTER_TOKENS.has(word) else unknown
		if not bucket.has(word):
			bucket.append(word)
	return {"terms": terms, "tokens": tokens, "unknown": unknown}


static func _is_space(code: int) -> bool:
	## What Python's str.split() (the reference's) treats as whitespace: ASCII 9-13 and 28-32, U+0085, U+00A0, U+1680, U+2000-200A, U+2028, U+2029, U+202F, U+205F, U+3000.
	return (code >= 9 and code <= 13) or (code >= 28 and code <= 32) or code == 0x85 or code == 0xA0 or code == 0x1680 or (code >= 0x2000 and code <= 0x200A) \
		or code == 0x2028 or code == 0x2029 or code == 0x202F or code == 0x205F or code == 0x3000


static func query_words(query: String, keep_case: bool = false) -> Array:
	## The words of a query, split on the reference's whitespace (see _is_space); lower case unless `keep_case` (what the window keeps and shows of what was typed).
	var out: Array = []
	var current := ""
	for ch in (query if keep_case else query.to_lower()):
		if _is_space(ch.unicode_at(0)):
			if current != "":
				out.append(current)
				current = ""
		else:
			current += ch
	if current != "":
		out.append(current)
	return out


static func _words(query: String) -> Array:
	return query_words(query)


static func _token_met(token: String, row: Dictionary, fixed: bool) -> bool:
	match token:
		":missing": return row["state"] == "missing"
		":errors": return ERROR_STATES.has(row["state"])
		":warnings": return WARNING_STATES.has(row["state"])
		":unsaved": return row["state"] == "unsaved"
		":fixed": return fixed
		":hidden": return bool(row["hidden"])
		":suppressed": return bool(row["suppressed"])
		":parts": return row["kind"] == "part"
		":assemblies": return row["kind"] == "assembly"
		":features": return row["kind"] == "feature"
		":sketches": return row.get("type") in ["sketch", "sketch_3d"]
		":mates": return row["kind"] == "mate"
	return false


static func filtered_rows(response: Dictionary, query: String, open: Array, grouping: bool, unsaved_part_ids: Array, features: Dictionary = {}, live: Dictionary = {}, items: Dictionary = {}, document_name: String = "") -> Dictionary:
	## {"rows", "unknown"} (spec 11): section 7's rows narrowed to the root, the matches and their ancestors, every row with `match`. An empty query is no filter (the rows
	## for `open`, every match false). The open keys are not changed: the caller keeps its own.
	if _words(query).is_empty():
		var plain: Array = visible_rows(response, open, grouping, unsaved_part_ids, features, {"live": live, "items": items, "document_name": document_name})
		for r in plain:
			r["match"] = false
		return {"rows": plain, "unknown": []}
	var parsed := parse_query(query)
	var terms: Array = parsed["terms"]
	var tokens: Array = parsed["tokens"]
	var trace := {}
	var everything: Array = visible_rows(response, [], grouping, unsaved_part_ids, features, {"all": true, "trace": trace, "live": live, "items": items, "document_name": document_name})
	var matches := {}
	if not terms.is_empty() or not tokens.is_empty():
		for r in everything:
			if NON_MATCHING_KINDS.has(r["kind"]):
				continue
			var label: String = str(r["label"]).to_lower()
			if r["kind"] == "folder":
				# Spec 15: a user folder matches by its name only (users name folders to find them): every name term in its label, and no known token.
				if not terms.is_empty() and tokens.is_empty() and terms.all(func(t): return label.contains(t)):
					matches[r["key"]] = true
				continue
			if terms.all(func(t): return label.contains(t)) and tokens.all(func(t): return _token_met(t, r, bool(trace[r["key"]]["fixed"]))):
				matches[r["key"]] = true
	var listed := {"": true}
	for k in matches:
		var key = k
		while key != null and not listed.has(key):
			listed[key] = true
			key = trace[key]["parent"]
	var opened := {}
	for k in listed:
		if k != "":
			opened[trace[k]["parent"]] = true # a listed row is open when something below it is listed
	var rows: Array = visible_rows(response, opened, grouping, unsaved_part_ids, features, {"listed": listed, "live": live, "items": items, "document_name": document_name})
	for r in rows:
		r["match"] = matches.has(r["key"])
	return {"rows": rows, "unknown": parsed["unknown"]}


# --- remembered open rows (section 12) -------------------------------------------------------------------------------------------------------------------------

const MAX_STORED_KEYS := 2000
const OPEN_KINDS := ["assembly", "part", "group", "folder", "mates_folder", "patterns_folder", "origin_folder", "bodies_folder", "planes_folder", "surfaces_folder", "curves_folder"]


static func restore_open_keys(response: Dictionary, stored: Array, limit: int = MAX_STORED_KEYS, live: Dictionary = {}) -> Array:
	## The stored keys that still name a row that can open, in the visible-row order of the tree with everything open and grouping on (whatever the current grouping, so a
	## switch off and on loses nothing), at most `limit`. Feature keys and the root's "" are never kept.
	var wanted := {}
	for k in stored:
		wanted[str(k)] = true
	var kept: Array = []
	for r in visible_rows(response, [], true, [], {}, {"all": true, "live": live}):
		if wanted.has(r["key"]) and OPEN_KINDS.has(r["kind"]) and bool(r["expandable"]):
			kept.append(r["key"])
	return kept.slice(0, limit)


# --- the window's rows from the endpoint's nodes -------------------------------------------------------------------------------------------------------------

static func rows_from_tree(nodes: Array, parent_path: Array, parent_part_id: String, parent_status_failed: bool, unsaved: Array) -> Array:
	## The endpoint's nodes -> this window's row dicts (same shape as rows_from_occurrences, with every level already fetched: `children` is an Array). The names are the
	## spec's (sibling_names); `state` is the spec's state slot; `placements` is "used N x"; `status_unavailable` marks the children of a level whose status failed.
	var names := sibling_names(nodes)
	var rows: Array = []
	for i in nodes.size():
		var n: Dictionary = nodes[i]
		var id := str(n.get("occurrence_id", ""))
		var resolved := str(n["resolved_part_id"]) if n.get("resolved_part_id") != null else ""
		var c = n.get("constraint")
		var has_c: bool = c is Dictionary
		var row := {
			"id": id,
			"name": names[i]["label"],
			"base_name": names[i]["base"],
			"override": _has_text(n.get("name_override")),
			"named": true,
			"resolved_part_id": resolved,
			"children": rows_from_tree(children_of(n), parent_path + [id], resolved, bool(n.get("status_failed", false)), unsaved),
			"expanded": false,
			"fixed": bool(n.get("fixed", false)),
			"backend_hidden": bool(n.get("hidden", false)),
			"suppressed": bool(n.get("suppressed", false)),
			"missing": str(n.get("kind", "")) == "missing",
			"path": parent_path + [id],
			"status": str(c.get("status", "")) if has_c else "",
			"dof": int(c.get("dof", -1)) if has_c else -1,
			"rigid_set": str(c["rigid_set"]) if has_c and c.get("rigid_set") is String else "",
			"state": state_of(n, unsaved),
			"node_kind": str(n.get("kind", "part")),
			"placements": _n(n.get("placements")),
			"has_folders": not node_folders(n).is_empty(), # (version 5: a level the node cap cut still opens onto its folders)
			"feature_count": _n(n.get("feature_count")), # (C9: a part with features opens, whether or not it has children)
			"status_unavailable": parent_status_failed,
			"parent_part_id": parent_part_id,
		}
		rows.append(row)
	for row in rows:
		row["set_note"] = set_note(rows, row)
		row["set_slot"] = set_colour_index(rows, str(row["rigid_set"]))
	return rows


static func merge_expanded(old_rows: Array, fresh: Array) -> Array:
	## A refreshed whole tree keeps what was open: a fresh row takes `expanded` from the old row with the same id (and Part), at every depth.
	var by_id := {}
	for row in old_rows:
		by_id[str(row["id"])] = row
	for row in fresh:
		var old: Dictionary = by_id.get(str(row["id"]), {})
		if old.is_empty() or str(old.get("resolved_part_id", "")) != str(row["resolved_part_id"]):
			continue
		row["expanded"] = old.get("expanded", false)
		if old.get("children") != null and row.get("children") != null:
			merge_expanded(old["children"], row["children"])
	return fresh


static func index_rows(rows: Array, out: Dictionary = {}) -> Dictionary:
	## path key -> row, over the whole fetched tree.
	for row in rows:
		out[path_key(row.get("path", []))] = row
		if row.get("children") != null:
			index_rows(row["children"], out)
	return out


static func carry_status(fresh: Dictionary, old: Dictionary) -> void:
	## A structure-only response (no ?status=true) keeps the last status answer for the nodes it shares with the previous response, so a refresh doesn't blank the
	## states while the new status is on its way. Copies constraint / mates counts / problems / status_failed where the fresh node has none.
	if old.is_empty():
		return
	var old_by_path := {}
	_index_nodes(children_of(old), old_by_path)
	_carry_into(fresh, old)
	_carry_nodes(children_of(fresh), old_by_path)


static func _index_nodes(nodes: Array, out: Dictionary) -> void:
	for n in nodes:
		out[node_key(n["path"])] = n
		_index_nodes(children_of(n), out)


static func _carry_nodes(nodes: Array, old_by_path: Dictionary) -> void:
	for n in nodes:
		var o: Dictionary = old_by_path.get(node_key(n["path"]), {})
		if not o.is_empty():
			_carry_into(n, o)
		_carry_nodes(children_of(n), old_by_path)


static func _carry_into(n: Dictionary, o: Dictionary) -> void:
	if n.get("constraint") == null and o.get("constraint") != null and bool(n.get("fixed", false)) == bool(o.get("fixed", false)):
		n["constraint"] = o["constraint"] # (not when `fixed` changed since: that old status describes the old state)
	if n.get("constraint") == null and not bool(n.get("fixed", false)) and (bool(o.get("pending", false)) or bool(o.get("fixed", false))):
		n["pending"] = true # (a structure-only answer for a part that was just floated: its old status is not carried, and "none" would be a guess)
	if n.get("problems") == null and o.get("problems") != null:
		n["problems"] = o["problems"]
	if n.get("mates") is Dictionary and o.get("mates") is Dictionary:
		for k in ["broken", "near", "held", "lost"]:
			if n["mates"].get(k) == null:
				n["mates"][k] = o["mates"].get(k)
	if bool(o.get("status_failed", false)):
		n["status_failed"] = true


static func clear_pending(response: Dictionary) -> void:
	## Drops every `pending` mark (the status call that was to settle them failed): the rows go back to the flag-based state.
	for n in children_of(response):
		n["pending"] = false
		clear_pending(n)


static func normalise_tree(response: Dictionary) -> void:
	## Makes every `children` of a response (the root's and each node's) an Array, so nothing downstream has to ask.
	response["children"] = children_of(response)
	response["folders"] = node_folders(response) # (version 5: the same for the user folders)
	for n in response["children"]:
		if n is Dictionary:
			normalise_tree(n)


static func set_node_fixed(response: Dictionary, path: Array, fixed: bool) -> void:
	## A Fix / Float done here, written into the held response at once: the flag changes and the old constraint (which describes the old state) is dropped.
	## Fixed reads as a pin (a fixed part is fixed whatever its mates). Floated is marked `pending`: the row says "updating" until a fresh status says what it is
	## now (it may be under-constrained, fully constrained, or free), never a blank that reads as "free and unmated".
	var nodes: Array = children_of(response)
	for i in path.size():
		var hit: Dictionary = {}
		for n in nodes:
			if str(n.get("occurrence_id", "")) == str(path[i]):
				hit = n
				break
		if hit.is_empty():
			return
		if i == path.size() - 1:
			hit["fixed"] = fixed
			hit["constraint"] = null
			hit["pending"] = not fixed
			return
		nodes = children_of(hit)
