extends RefCounted
## D8 (Tree T3, docs/feature-tree-review-2026-11-11.md R3 and R7): the pure rules behind the level folders' items, the laser hover, the leader line and Frame, kept out of
## occurrence_tree_view.gd so a headless test can reach them without a scene (tests/tree_d8.gd).
##
##   Folder and item keys   spec 14: `<owner key>#mates` / `#patterns` (the root's `#mates`), an item `<folder key>#item:<id>`.
##   Items                  one level's `/mates` and `/component-patterns` listings -> the model's item dictionaries (spec 14: {id, label, status, suppressed, held, lost}).
##   Placement paths        a mate's reference names an occurrence path FROM ITS LEVEL's Part (`outer/inner`); under a placement at `placement` (the occurrence ids from
##                          the tree's root) its node is the one whose group path is `placement + outer/inner`. So a sub-assembly placed twice lights the placement whose
##                          row was pressed, never the other one.
##   Leader line, Frame     when the selection is out of view or far, and where Frame puts your head.

const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const GroupIndex := preload("res://scripts/group_index.gd")
const Model := preload("res://scripts/tree/occurrence_tree_model.gd")

const MATES := "mates"
const PATTERNS := "patterns"
const ITEM_MARK := "#item:"
const LEADER_FAR_M := 3.0 ## a selection further than this from your head gets the leader line
const LEADER_VIEW_COS := 0.64 ## ... and one outside about 50 degrees of where you look (a headset's view is roughly 100 degrees across)
const FRAME_FILL := 0.6 ## Frame: the selection's bounding sphere fills this much of the view's half-angle
const FRAME_FOV_DEG := 90.0 ## the view Frame plans for (a headset's is about 90-100 degrees across)
const FRAME_MIN_M := 0.6 ## never closer than this (an arm's length and a bit: comfortable)
const FRAME_MAX_M := 25.0
const ROOM_MARGIN_M := 0.25 ## Frame inside a room keeps your head this far inside its walls


# --- keys --------------------------------------------------------------------------------------------------------------------------------------------------

static func folder_key(owner_key: String, what: String) -> String:
	return "%s#%s" % [owner_key, what]


static func folder_what(key: String) -> String:
	## "mates" / "patterns" for a level folder's key, "" for any other key.
	if key.ends_with("#" + MATES):
		return MATES
	if key.ends_with("#" + PATTERNS):
		return PATTERNS
	return ""


static func folder_owner(key: String) -> String:
	## The owning row's key of a level folder's key ("" = the root, or not a folder key: ask folder_what first).
	var what := folder_what(key)
	return key.left(key.length() - what.length() - 1) if what != "" else ""


static func item_folder(item_key: String) -> String:
	var at := item_key.rfind(ITEM_MARK)
	return item_key.left(at) if at >= 0 else ""


static func item_id(item_key: String) -> String:
	var at := item_key.rfind(ITEM_MARK)
	return item_key.substr(at + ITEM_MARK.length()) if at >= 0 else ""


static func owner_path(owner_key: String) -> Array:
	## The placement path of an owning row's key (the root's "" is []).
	return [] if owner_key == "" else Array(owner_key.split("/"))


# --- items (spec 14) ---------------------------------------------------------------------------------------------------------------------------------------

static func mate_items(raw: Array) -> Array:
	## One level's `/mates` listing -> [{id, label, status, suppressed, held, lost}], in the listing's order, labelled as spec 14 says (Model.mate_names).
	var mates: Array = raw.filter(func(m) -> bool: return m is Dictionary and str(m.get("id", "")) != "")
	var names := Model.mate_names(mates)
	var out: Array = []
	for i in mates.size():
		var m: Dictionary = mates[i]
		var lost = m.get("lost_references")
		out.append({"id": str(m["id"]), "label": str(names[i]), "status": str(m.get("status", "ok")) if m.get("status") != null else "ok",
			"suppressed": bool(m.get("suppressed", false)), "held": bool(m.get("held", false)), "lost": lost is Array and not (lost as Array).is_empty()})
	return out


static func pattern_items(raw: Array) -> Array:
	## One level's `/component-patterns` listing -> [{id, label, suppressed}] (Model.pattern_names).
	var patterns: Array = raw.filter(func(p) -> bool: return p is Dictionary and str(p.get("id", "")) != "")
	var names := Model.pattern_names(patterns)
	var out: Array = []
	for i in patterns.size():
		out.append({"id": str(patterns[i]["id"]), "label": str(names[i]), "suppressed": bool(patterns[i].get("suppressed", false))})
	return out


static func unfetched_levels(resp: Dictionary, fetched_parts: Dictionary) -> int:
	## How many assembly levels of the tree have mates whose listing has not been read (the filter's ":mates" can find only fetched ones). Counted per Part: a
	## sub-assembly placed twice is one listing.
	var parts := {}
	_collect_mate_parts(resp, str(resp.get("part_id", "")), parts)
	var n := 0
	for p in parts:
		if not fetched_parts.has(p):
			n += 1
	return n


static func _collect_mate_parts(node: Dictionary, part_id: String, out: Dictionary) -> void:
	var mates = node.get("mates")
	if mates is Dictionary and int(mates.get("count", 0) if mates.get("count") != null else 0) > 0 and part_id != "":
		out[part_id] = true
	for child in Model.children_of(node):
		if child is Dictionary:
			_collect_mate_parts(child, str(child.get("resolved_part_id", "")) if child.get("resolved_part_id") != null else "", out)


# --- what an item stands for in the world ------------------------------------------------------------------------------------------------------------------

static func ref_path(placement: Array, occurrence_id: String) -> Array:
	## A mate reference's occurrence (a `/`-joined path from its level's Part; "" = the level's own content) under the placement at `placement`.
	var out := placement.duplicate()
	if occurrence_id != "":
		out.append_array(Array(occurrence_id.split("/")))
	return out


static func node_at(nodes: Array, root: String, path: Array, room_id: int = 0) -> Node3D:
	## The one part whose group path is `path` (visible first), or null. A world not yet indexed into paths answers a top-level path by its occurrence id.
	var fallback: Node3D = null
	var any_indexed := false
	for n in nodes:
		if not is_instance_valid(n) or not (n is Node3D):
			continue
		if n.has_meta("group_path"):
			any_indexed = true
			if str(n.get_meta("group_root", "")) == root and int(n.get_meta("room_id", 0)) == room_id and GroupIndex.path_of(n) == path:
				if (n as Node3D).is_visible_in_tree():
					return n
				if fallback == null:
					fallback = n
	if fallback != null or any_indexed or path.size() != 1:
		return fallback
	for n in nodes:
		if is_instance_valid(n) and n is Node3D and str(n.get_meta("occurrence_id", "")) == str(path[0]) and int(n.get_meta("room_id", 0)) == room_id:
			return n
	return null


static func resolver(nodes: Array, root: String, placement: Array, room_id: int = 0) -> Callable:
	## For mates_tool.highlight_for: a reference's occurrence id -> its node under THIS placement.
	return func(occurrence_id: String) -> Node3D: return node_at(nodes, root, ref_path(placement, occurrence_id), room_id)


static func mate_parts(mate: Dictionary, nodes: Array, root: String, placement: Array, room_id: int = 0) -> Array:
	## The parts a mate's references reach under the placement (each once): a reference to a sub-assembly occurrence takes every part under it.
	var out: Array = []
	for ref in mate.get("references", []):
		if not (ref is Dictionary):
			continue
		var occs: Array = [str(ref.get("occurrence_id", ""))]
		var mid = ref.get("midplane")
		if mid is Dictionary and mid.get("b_occurrence_id") != null:
			occs.append(str(mid["b_occurrence_id"]))
		for occ in occs:
			var path := ref_path(placement, occ)
			var exact := node_at(nodes, root, path, room_id)
			var found: Array = [exact] if exact != null else GroupIndex.members_of(nodes, root, path, room_id)
			for n in found:
				if not out.has(n):
					out.append(n)
	return out


static func pattern_copies(nodes: Array, root: String, placement: Array, pattern_id: String, room_id: int = 0) -> Array:
	## A component pattern's copies under the placement: the parts whose path segment at the level is `<source>#pattern:<pattern id>:<i>` (and what stands under a copy).
	var mark := "#pattern:%s:" % pattern_id
	var depth := placement.size()
	var out: Array = []
	for n in GroupIndex.members_of(nodes, root, placement, room_id):
		var p: Array = GroupIndex.path_of(n)
		if p.size() > depth and str(p[depth]).contains(mark):
			out.append(n)
	return out


# --- the leader line and Frame -----------------------------------------------------------------------------------------------------------------------------

static func needs_leader(head: Transform3D, point: Vector3) -> bool:
	## R3: a thin line from the row to the part when the part is far (over 3 m) or outside the view (more than about 50 degrees off where you look).
	var to_point := point - head.origin
	if to_point.length() > LEADER_FAR_M:
		return true
	if to_point.length() < 0.001:
		return false
	return (-head.basis.z).dot(to_point.normalized()) < LEADER_VIEW_COS


static func bounds_of(nodes: Array) -> AABB:
	## The world box round the parts (their meshes' boxes); an empty AABB (size 0) when none has a box.
	var box := AABB()
	var first := true
	for n in nodes:
		if not is_instance_valid(n) or not (n is Node3D):
			continue
		var b := (n as MeshInstance3D).global_transform * HiddenBodies.place_of(n) if n is MeshInstance3D else AABB((n as Node3D).global_position, Vector3.ZERO)
		box = b if first else box.merge(b)
		first = false
	return box


static func frame_spot(box: AABB, head: Transform3D, room_volume: RefCounted = null) -> Dictionary:
	## Frame: where your head goes so the box fills the view at a comfortable distance: on the line from where you stand to the box's centre (level, at your own eye height),
	## between FRAME_MIN_M and FRAME_MAX_M from the centre, turned to face it. Inside a room the spot is kept inside its walls (ROOM_MARGIN_M in). {position, yaw, distance}.
	var centre := box.get_center()
	var radius := maxf(box.size.length() * 0.5, 0.01)
	var half_angle := deg_to_rad(FRAME_FOV_DEG * 0.5) * FRAME_FILL
	var distance := clampf(radius / tan(half_angle), FRAME_MIN_M, FRAME_MAX_M)
	var away := head.origin - centre
	away.y = 0.0
	if away.length() < 0.001:
		away = head.basis.z # (you stand over it: step back the way you face)
		away.y = 0.0
	away = away.normalized() if away.length() > 0.001 else Vector3.BACK
	var position := centre + away * distance
	position.y = head.origin.y
	if room_volume != null:
		var local: Vector3 = room_volume.to_local(position)
		var half: Vector3 = room_volume.half
		local.x = clampf(local.x, -maxf(half.x - ROOM_MARGIN_M, 0.0), maxf(half.x - ROOM_MARGIN_M, 0.0))
		local.z = clampf(local.z, -maxf(half.z - ROOM_MARGIN_M, 0.0), maxf(half.z - ROOM_MARGIN_M, 0.0))
		position = room_volume.xform * local
		position.y = head.origin.y
	var look := centre - position
	look.y = 0.0
	var yaw := atan2(-look.x, -look.z) if look.length() > 0.001 else 0.0
	return {"position": position, "yaw": yaw, "distance": Vector2(position.x - centre.x, position.z - centre.z).length()}


static func group_member_paths(resp: Dictionary, group_key: String) -> Array:
	## The paths of a group row's members (spec 4: `<parent key>/#group:<first occurrence id>`), from the tree answer; [] when it is not there any more.
	var at := group_key.rfind("#group:")
	if at < 0:
		return []
	var parent_key := group_key.left(at).trim_suffix("/")
	var first := group_key.substr(at + "#group:".length())
	var parent_path: Array = owner_path(parent_key)
	var node: Dictionary = resp
	for occ in parent_path:
		var next := {}
		for c in Model.children_of(node):
			if str(c.get("occurrence_id", "")) == str(occ):
				next = c
				break
		if next.is_empty():
			return []
		node = next
	var siblings := Model.children_of(node)
	for top in Model.level_plan(node, true):
		for entry in (top["items"] if top.has("folder") else [top]): # (version 5: a group inside a user folder)
			var members: Array = entry["members"]
			if bool(entry["group"]) and str(siblings[members[0]].get("occurrence_id", "")) == first:
				return members.map(func(i) -> Array: return parent_path + [str(siblings[i]["occurrence_id"])])
	return []


static func listed_ancestor(descs_keys: Dictionary, resp: Dictionary, path: Array, grouping: bool) -> String:
	## World -> tree hover: the key of the row to mark for the part at `path`: its own row when listed, else the nearest listed ancestor (an occurrence row, or a closed
	## group holding one). `descs_keys` is the set of keys listed now. "" when none is listed (the root row is never marked: it stands for everything).
	var groups := {}
	if not resp.is_empty():
		for k in Model.reveal_keys(resp, path, grouping):
			if str(k).contains("#group:"):
				groups[str(k).left(str(k).rfind("#group:")).trim_suffix("/")] = str(k) # (parent key -> the group the path's node sits in at that level)
	for i in range(path.size(), 0, -1):
		var key := Model.path_key(path.slice(0, i))
		if descs_keys.has(key):
			return key
		var parent := Model.path_key(path.slice(0, i - 1))
		if groups.has(parent) and descs_keys.has(groups[parent]):
			return groups[parent]
	return "" # (the root row stands for everything: marking it says nothing)


static func item_actions(on_scope_level: bool, is_mate: bool, ctx: Dictionary) -> Array:
	## The bar of a selected mate or pattern row, [{id, label, enabled, why}] as Model.actions_for. `ctx`: {has_nodes, room_text ("" = this scope has no rooms), room_why
	## (why Room is greyed, "" = it is not)}. A mate on the scope's own level can be deleted (two presses); one on another level is edited in that level's room (VR's form
	## of the flat app's "Focus here to edit", 12.8 answer 4). A pattern has no edits.
	var has_nodes := bool(ctx.get("has_nodes", false))
	var out: Array = [{"id": "frame", "label": "Frame", "enabled": has_nodes, "why": "" if has_nodes else "nothing of it is on screen"}]
	if not is_mate:
		return out
	if on_scope_level:
		out.append({"id": "delete_mate", "label": "Delete", "enabled": true, "why": ""})
	else:
		var why := str(ctx.get("room_why", ""))
		out.append({"id": "item_room", "label": str(ctx.get("room_text", "Room")) if str(ctx.get("room_text", "")) != "" else "Room", "enabled": why == "", "why": why})
	return out
