extends Node
## O5b (docs/origin-scope.md sections 8 and 10, owner decision D5): the Origin point and axes of a placed component, drawn and picked in the world while the Mates tool or
## Measure is picking. "In hand" is what Flutter calls it: the assembly's own Origin (always, while a tool picks: it is the one a component is mated TO), the component under the
## laser, the one selected, and any component an Origin item of which is picked or is named by the mate selected on the tablet. Other components' Origins stay undrawn (docs/origin-scope.md
## section 14: "Showing other parts' Origins in 3D outside a mate picker" is not built).
##
## An Origin has no collider, so a pick is a hand-made ray test (origin_axes.gd `pick`, origin_pick.gd) in the frame of the node it is drawn on: a part node's own frame is the
## occurrence's pose in millimetres, assembly_root's the assembly's. The drawing lives on a holder of its own, whose transform follows the target each frame, so no node of the arena
## (and no part's bounding box) changes.

const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const OriginAxes := preload("res://scripts/design_table/origin_axes.gd")
const OriginPick := preload("res://scripts/origin_pick.gd")
const ROOT := "<assembly>" ## the key of the assembly's own Origin in the hand and chosen tables
const REACH_M := 0.02 ## how far from a drawn line the laser may pass and still be on it (the point gets twice)
const FACE_BIAS_M := 0.01 ## an Origin item wins over a face the laser also meets when it is no more than this much further along (an origin often sits ON a corner of a part)
const MIN_LENGTH_M := 0.06 ## the shortest an axis is drawn, in the world
const MAX_LENGTH_M := 0.40 ## and the longest

var assembly_root: Node3D ## the assembly's frame (main.gd)
var mates_tool = null ## picked_origins() / mate_highlight_origins()
var measure_tool = null ## picked_origins()

var _holders := {} ## target key (the Node3D's instance id, or ROOT) -> {holder: Node3D, axes: Node3D, target: Node3D}
var _hands := {} ## hand instance id -> {keys: Array, hot: {key, item}}


func _ready() -> void:
	set_process(true)


func is_drawing() -> bool:
	return not _holders.is_empty()


func drawn_keys() -> Array:
	return _holders.keys()


func hover(hand: Object, ray_origin: Vector3, ray_dir: Vector3, part: Node3D, part_distance: float, selected: Node3D) -> Dictionary:
	## The Origin item the laser (ray_origin, ray_dir in the world) is on, or {}: {part (Node3D, or null for the assembly's own), item, point (world), distance}. `part` is the part the
	## ray also meets (its face is `part_distance` away, -1 when it meets none): a face wins when it is clearly nearer. Draws the Origins in hand and lights the one hit. A hand calls this
	## each frame while a picking tool is on and release() when it is not.
	var targets: Array = []
	if _usable(assembly_root):
		targets.append(assembly_root)
	for n in [part, selected]:
		if _usable(n) and not targets.has(n) and n.has_meta("occurrence_id") and str(n.get_meta("occurrence_id")) != "":
			targets.append(n)
	var hand_id := hand.get_instance_id()
	var keys: Array = []
	var best := {}
	for t in targets:
		var key: Variant = _key_of(t)
		keys.append(key)
		var entry := _ensure(key, t)
		if entry.is_empty():
			continue
		var inverse := (entry["holder"] as Node3D).global_transform.affine_inverse() if (entry["holder"] as Node3D).is_inside_tree() else Transform3D.IDENTITY
		var found: Dictionary = (entry["axes"] as Node3D).call("pick", inverse * ray_origin, inverse.basis * ray_dir, REACH_M)
		if found.is_empty():
			continue
		var point_world: Vector3 = (entry["holder"] as Node3D).global_transform * (found["point"] as Vector3)
		var distance := ray_origin.distance_to(point_world)
		if best.is_empty() or distance < float(best["distance"]):
			best = {"part": null if t == assembly_root else t, "key": key, "item": str(found["item"]), "point": point_world, "distance": distance}
	if not best.is_empty() and part_distance >= 0.0 and float(best["distance"]) > part_distance + FACE_BIAS_M:
		best = {} # (a face of the part is clearly in front)
	_hands[hand_id] = {"keys": keys, "hot": {"key": best.get("key", ""), "item": best.get("item", "")}}
	sync()
	if best.is_empty():
		return {}
	best.erase("key")
	return best


func release(hand: Object) -> void:
	## The hand's laser is not picking Origins (no tool, or another one): its hover goes, and the drawing with it when no hand wants it.
	if _hands.erase(hand.get_instance_id()):
		sync()


func clear() -> void:
	_hands.clear()
	sync()


func sync() -> void:
	## Draws what is wanted (the assembly's, the hands' targets, the nodes of picked / selected-mate items) and lights the hot and chosen items; frees the rest.
	var wanted := {}
	for h in _hands.values():
		for key in h["keys"]:
			wanted[key] = true
	var chosen := _chosen()
	for key in chosen:
		wanted[key] = true
	if _hands.is_empty() and chosen.is_empty():
		wanted.clear()
	for key in _holders.keys():
		if not wanted.has(key) or not _usable(_holders[key]["target"]):
			(_holders[key]["holder"] as Node).queue_free()
			_holders.erase(key)
	var hot_by_key := {}
	for h in _hands.values():
		if str(h["hot"]["key"]) != "":
			hot_by_key[h["hot"]["key"]] = h["hot"]["item"]
	for key in _holders:
		var axes: Node3D = _holders[key]["axes"]
		axes.call("set_hover", str(hot_by_key.get(key, "")))
		axes.call("set_chosen", chosen.get(key, []))


func _chosen() -> Dictionary:
	## key -> [items] the picks and the selected mate name; the node of a placed component is drawn (created) here when it is not yet.
	var out := {}
	var lists: Array = []
	for tool in [mates_tool, measure_tool]:
		if tool != null and is_instance_valid(tool) and bool(tool.get("active")):
			lists.append(tool.picked_origins())
	if mates_tool != null and is_instance_valid(mates_tool):
		lists.append(mates_tool.mate_highlight_origins())
	for list in lists:
		for o in list:
			var node = o.get("part") # (untyped: a part freed since the pick is no instance to assign)
			if node != null and not is_instance_valid(node):
				continue
			if node == null:
				node = assembly_root
			if not _usable(node):
				continue
			var key: Variant = _key_of(node)
			_ensure(key, node)
			if not out.has(key):
				out[key] = []
			if not (out[key] as Array).has(str(o["item"])):
				(out[key] as Array).append(str(o["item"]))
	return out


func _key_of(node: Node3D) -> Variant:
	return ROOT if node == assembly_root else node.get_instance_id()


func _usable(node) -> bool:
	return node != null and is_instance_valid(node) and node is Node3D and (node as Node3D).is_inside_tree()


func _ensure(key: Variant, target: Node3D) -> Dictionary:
	if _holders.has(key):
		return _holders[key]
	if not is_inside_tree():
		return {}
	var holder := Node3D.new()
	holder.name = "OriginOf%s" % ("Assembly" if key is String else str(target.name))
	add_child(holder)
	var scale_m_per_mm := maxf(target.global_transform.basis.get_scale().x, 0.000001)
	var axes := OriginAxes.new()
	axes.name = "OriginAxes"
	holder.add_child(axes)
	axes.setup(clampf(_diagonal_mm(target) * 0.6, MIN_LENGTH_M / scale_m_per_mm, MAX_LENGTH_M / scale_m_per_mm), scale_m_per_mm)
	holder.global_transform = target.global_transform
	_holders[key] = {"holder": holder, "axes": axes, "target": target}
	return _holders[key]


func _diagonal_mm(target: Node3D) -> float:
	## How big the thing is in its own millimetres: a part's bounding box, the assembly's union of its parts'.
	if target is MeshInstance3D:
		return HiddenBodies.box_of(target).size.length()
	var to_local := target.global_transform.affine_inverse()
	var box := AABB()
	var first := true
	for n in get_tree().get_nodes_in_group("grabbable_parts"):
		if n is MeshInstance3D and (n as MeshInstance3D).is_visible_in_tree() and not HiddenBodies.shows_nothing(n):
			var part_box: AABB = to_local * (n as MeshInstance3D).global_transform * (n as MeshInstance3D).get_aabb()
			box = part_box if first else box.merge(part_box)
			first = false
	return box.size.length()


func _process(_delta: float) -> void:
	for key in _holders:
		var entry: Dictionary = _holders[key]
		var target: Node3D = entry["target"]
		if _usable(target):
			(entry["holder"] as Node3D).global_transform = target.global_transform
