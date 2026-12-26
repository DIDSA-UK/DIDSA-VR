extends RefCounted
## 3D sketch on the table: what the right hand points with, and where. The tip of the controller draws when it is within reach of the sketch, else the laser. Turns
## the world into the sketch's mm at the scale the part is shown at. No scene: transforms in, aims out.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const CutBox := preload("res://scripts/design_table/cut_box.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")

enum With { NOTHING, LASER, TIP }

var with := With.NOTHING ## what draws now
var tip_at := Vector3.ZERO ## the tip, in the world
var cut: CutBox = null ## what the part is cut off at on the table, in the world; null while it is whole. Nothing outside it is pointed at
var _hand: Transform3D ## as they were when the last aim was made
var _part: Transform3D
var _known := false
var _known_with := With.NOTHING


static func tip_of(hand: Transform3D) -> Vector3:
	return hand.origin - hand.basis.z.normalized() * Feel.TIP_AHEAD


func forget() -> void:
	## The hand points at something else.
	with = With.NOTHING
	_known = false


func choose(hand: Transform3D, part: Transform3D, box: AABB, in_run: bool, held: bool, beside: Array = []) -> With:
	## Tip or laser. `box`: the sketch and the part, in mm. `held`: the trigger is down, and then nothing changes. The change from one to the other has two distances:
	## a nearer one to go in and a farther one to go out. `beside`: more boxes that the laser can point at, but that the tip does not count as being at the sketch.
	tip_at = tip_of(hand)
	if held and with != With.NOTHING:
		return with
	var scale := part.basis.x.length()
	var to_mm := part.affine_inverse()
	var tip: Vector3 = to_mm * tip_at
	var off := (tip - tip.clamp(box.position, box.end)).length() * scale
	if cut != null:
		off = maxf(off, tip_at.distance_to(cut.nearest(tip_at)))
	var tip_out := Feel.TIP_OUT_RUN if in_run else Feel.TIP_OUT
	if off <= (tip_out if with == With.TIP else Feel.TIP_IN):
		with = With.TIP
		return with
	var past: float = (Feel.LASER_OUT if with == With.LASER else Feel.LASER_IN) / scale
	var from: Vector3 = to_mm * hand.origin
	var along := -(to_mm.basis * hand.basis.z)
	var t: Vector2 = Vector2(0.0, INF) if cut == null else cut.grown(past * scale).span(hand.origin, -hand.basis.z)
	if t.x > t.y:
		with = With.NOTHING
	elif t.y == INF:
		with = With.LASER if ([box] + beside).any(func(b: AABB) -> bool: return b.grow(past).has_point(from) or b.grow(past).intersects_ray(from, along) != null) else With.NOTHING
	else:
		with = With.LASER if ([box] + beside).any(func(b: AABB) -> bool: return b.grow(past).intersects_segment(from + along * t.x, from + along * t.y) != null) else With.NOTHING
	return with


func aims(hand: Transform3D, camera: Transform3D, part: Transform3D, holds_part: bool) -> Array:
	## What to give to `Session.aim_at`, in order, each as [aim, part_moved]: nothing when neither the hand nor the part has moved. When both have, the part's own
	## part of it comes first, so that a part that is held still by the other hand never looks like a hand that points somewhere else.
	## `holds_part`: this hand has the part in its grip, so it points nowhere.
	var part_moved := _known and not _same(part, _part)
	var hand_moved := not _known or with != _known_with or not _same(hand, _hand)
	if not part_moved and not hand_moved:
		return []
	var out := []
	if part_moved:
		var still := hand if holds_part else _hand
		out.append([_aim(still, camera, part), true])
	if hand_moved and not (part_moved and holds_part):
		out.append([_aim(hand, camera, part), false])
		_hand = hand
	elif holds_part:
		_hand = hand
	_part = part
	_known = true
	_known_with = with
	return out


func aim(hand: Transform3D, camera: Transform3D, part: Transform3D) -> Aim:
	return _aim(hand, camera, part)


static func _same(a: Transform3D, b: Transform3D) -> bool:
	if a.origin.distance_to(b.origin) > Feel.STILL_MOVE:
		return false
	var scale := maxf(a.basis.x.length(), 1e-12)
	return a.basis.x.distance_to(b.basis.x) <= Feel.STILL_TURN * scale and a.basis.y.distance_to(b.basis.y) <= Feel.STILL_TURN * scale


func _aim(hand: Transform3D, camera: Transform3D, part: Transform3D) -> Aim:
	var to_mm := part.affine_inverse()
	var mm := 1.0 / part.basis.x.length() # for one metre
	var right := to_mm.basis * camera.basis.x
	var up := to_mm.basis * camera.basis.y
	var a: Aim
	if with == With.TIP:
		var tip := tip_of(hand)
		a = Aim.tip(to_mm * tip, Feel.TIP_REACH * mm, to_mm.basis * (tip - camera.origin), right, up)
	else:
		a = Aim.ray(to_mm * hand.origin, to_mm.basis * -hand.basis.z, right, up, Feel.LASER_REACH_AT_HAND * mm, Feel.LASER_REACH_PER_METRE)
	a.cut = null if cut == null else cut.seen_from(part)
	return a
