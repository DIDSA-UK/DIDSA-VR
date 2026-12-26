extends RefCounted
## 3D sketch: one point being dragged. As DIDSA-CAD's client/lib/sketch3d/point_drag.dart, plus the tip.
##
## A ray has two directions and a point up to three: it moves in the plane that faces the user most of those it is free in, or along its one free axis. A tip is
## in space, so it takes the point along every axis it is free in. What shares a coordinate with it moves along at once (`shared` in the server's answer); all
## other sizes and relations are the server's when it is let go.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const EDGE_ON := 0.12 ## a plane less open to the user than this is as good as edge on: a small move of the hand would be a very long one in it

var point_id := ""
var from: PackedFloat64Array
var to: PackedFloat64Array

var _state: State
var _shared: Dictionary ## as the server gave it: equal numbers are one coordinate, 0 can not move. A point that is not in it is free


func _init(state: State, id: String, shared: Dictionary) -> void:
	_state = state
	point_id = id
	_shared = shared
	from = state.place_of(id)
	to = from


static func free_axes(shared: Dictionary, id: String) -> Array:
	var numbers: Variant = shared.get(id)
	return range(3).filter(func(k: int) -> bool: return numbers == null or int(numbers[k]) != 0)


static func can_move(shared: Dictionary, id: String) -> bool:
	return id != State.ORIGIN and not free_axes(shared, id).is_empty()


func move_to(aim: Aim, snap: bool) -> void:
	var free := free_axes(_shared, point_id)
	var at := from.duplicate()
	if aim.is_tip:
		for k in free:
			at[k] = aim.origin[k]
	else:
		var seen := func(k: int) -> float: return absf(aim.direction[k])
		if free.size() == 3:
			free.erase(free.reduce(func(a: int, b: int) -> int: return b if seen.call(b) > seen.call(a) else a))
		# Along the one of the two that shows most.
		if free.size() == 2 and seen.call(3 - free[0] - free[1]) < EDGE_ON:
			free.erase(free[0] if seen.call(free[0]) > seen.call(free[1]) else free[1])
		if free.size() == 1:
			var unit := G.axis_vector(free[0])
			# It points at the user, so nothing can be told from the hand.
			if G.length(aim.seen(unit)) < EDGE_ON:
				return
			at[free[0]] += aim.along(from, unit)
		else:
			var hit: Variant = aim.on_plane(from, G.axis_vector(3 - free[0] - free[1]))
			if hit == null:
				return # the hand points away from it
			for k in free:
				at[k] = hit[k]
	var step := G.nice_step(Aim.STEP * aim.reach_at(from))
	for k in free:
		if absf(at[k] - from[k]) < step / 2.0:
			at[k] = from[k]
		elif snap:
			at[k] = G.round_to(at[k], step)
	to = at


func places() -> Dictionary:
	## Where it leaves the points that move, by id.
	if to == from:
		return {}
	var numbers: Variant = _shared.get(point_id)
	var by := {}
	for k in 3:
		if numbers != null and to[k] != from[k]:
			by[int(numbers[k])] = to[k] - from[k]
	var out := {}
	if not by.is_empty():
		for id in _shared:
			var its: Array = _shared[id]
			if id == point_id or not its.any(func(n: Variant) -> bool: return by.has(int(n))):
				continue
			var at: Variant = _state.place_of(id)
			if at != null:
				out[id] = G.v(at[0] + by.get(int(its[0]), 0.0), at[1] + by.get(int(its[1]), 0.0), at[2] + by.get(int(its[2]), 0.0))
	out[point_id] = to
	return out
