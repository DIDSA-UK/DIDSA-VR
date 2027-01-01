extends MeshInstance3D
## A dot at each joint of the open frame (a child of the part's copy, or of frame_in_world.gd, in its mm): as large however large the part is shown, and seen through the
## members. At true size they may be metres away: beyond `near` metres from the eye they grow with the distance, and so does the reach of the laser.

const Strokes := preload("res://scripts/design_table/sketch3d/strokes.gd")
const CutBox := preload("res://scripts/design_table/cut_box.gd")
const Look := preload("res://scripts/design_table/fabrication/look.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")

var built := 0
var _joints: Array = []
var _key := []
var _near := 0.0 ## 0: they never grow


func _init(near := 0.0) -> void:
	_near = near
	name = "JointDots"
	var m := Strokes.material(true, 6)
	(m.next_pass as ShaderMaterial).set_shader_parameter("fade", Look.DOT_BEHIND) # (a joint is inside its members)
	for pass_ in [m, m.next_pass]:
		(pass_ as ShaderMaterial).set_shader_parameter("near", near)
	material_override = m
	cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	extra_cull_margin = 16.0


func show_joints(layout: FrameLayout, open: Array, hovered: Array) -> void:
	## `open`, `hovered`: the ends of the joint the panel is about, and of the one under the laser.
	var key := [layout, open, hovered]
	if key == _key:
		return
	_key = key.duplicate(true)
	_key[0] = layout
	_joints = layout.answer["joints"] if layout != null else []
	var s := Strokes.new()
	for j in _joints:
		var at := FrameLayout.vec(j["at"])
		var colour := Look.DOT_USUAL
		if not open.is_empty() and FrameLayout.same_ends(open, j["ends"]):
			colour = Look.CHOSEN
		elif not layout.warnings_at(j["ends"]).is_empty():
			colour = Look.DOT_WARNED
		elif j.get("chosen", false):
			colour = Look.DOT_MADE
		var r := Look.DOT_HOVERED if not hovered.is_empty() and FrameLayout.same_ends(hovered, j["ends"]) else Look.DOT
		s.disc(at, colour, r)
	s.put_in(self)
	built += 1


func under(part: Node3D, origin: Vector3, dir: Vector3, within := INF, seen := Callable()) -> Dictionary:
	## {joint, distance} of the dot that the laser passes nearest, or {}: not further than `within`, and only where `seen(place in the world)`.
	var cut: CutBox = CutBox.on(part)
	var best := {}
	var gap := Look.DOT_REACH
	for j in _joints:
		var at := FrameLayout.vec(j["at"])
		if cut != null and not cut.contains(at):
			continue
		var world := part.global_transform * at
		var along := (world - origin).dot(dir)
		var off := world.distance_to(origin + dir * along) / (maxf(along / _near, 1.0) if _near > 0.0 else 1.0)
		if along > 0.0 and along < within and off < gap and (not seen.is_valid() or seen.call(world)):
			gap = off
			best = {"joint": j, "distance": along}
	return best
