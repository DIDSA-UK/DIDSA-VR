extends Node3D
## The ways to make one corner as small models of it, in a row over the table's back edge (a child of the table), or before the user for a joint that was opened in the world: each on a plate with its name, all of one size, turned
## as the part is. A pull on one makes the corner so.

const Look := preload("res://scripts/design_table/fabrication/look.gd")
const MembersView := preload("res://scripts/design_table/fabrication/members_view.gd")

var plates: Array = [] ## {node, model, plate (its material), words}
var hovered := -1
var chosen := -1
var _middle := Vector3.ZERO
var _scale := 1.0


func _init() -> void:
	name = "CornerModels"
	visible = false


func clear() -> void:
	for p in plates:
		p["node"].queue_free()
	plates = []
	hovered = -1
	chosen = -1
	visible = false


func show_options(options: Array, words: Array, colour_of: Callable, font_size: int) -> void:
	## `words`: what each is called. `colour_of.call(member id)`: the colour of a body.
	clear()
	if options.is_empty():
		return
	var box := AABB()
	for option in options:
		for b in option["bodies"]:
			for p in b["mesh"]["places"]:
				box = AABB(p, Vector3.ZERO) if box == AABB() else box.expand(p)
	_middle = box.get_center()
	_scale = Look.CORNER_SIZE / maxf(box.size.length(), 0.001)
	var step := Look.PLATE.x + Look.PLATE_GAP
	for i in options.size():
		var node := Node3D.new()
		node.position = Vector3((i - (options.size() - 1) * 0.5) * step, 0.0, 0.0)
		add_child(node)
		var plate := MeshInstance3D.new()
		var quad := QuadMesh.new()
		quad.size = Look.PLATE
		plate.mesh = quad
		plate.position.z = -Look.CORNER_SIZE * 0.5
		var its := StandardMaterial3D.new()
		its.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		its.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		plate.material_override = its
		node.add_child(plate)
		var model := _model(options[i], colour_of)
		node.add_child(model)
		var label := Label3D.new()
		var warned: bool = not options[i].get("warnings", []).is_empty()
		label.text = ("⚠ " if warned else "") + words[i]
		label.modulate = Look.DOT_WARNED if warned else Color.WHITE
		label.font_size = font_size
		label.pixel_size = 0.0004
		label.width = Look.PLATE.x / label.pixel_size * 0.94
		label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		label.vertical_alignment = VERTICAL_ALIGNMENT_BOTTOM
		label.position = Vector3(0.0, -Look.PLATE.y * 0.5 + 0.006, -Look.CORNER_SIZE * 0.5 + 0.002)
		label.render_priority = 2 # (else the plate is drawn over it)
		label.outline_render_priority = 1
		node.add_child(label)
		plates.append({"node": node, "model": model, "plate": its, "words": words[i]})
	_paint()
	visible = true


func _model(option: Dictionary, colour_of: Callable) -> Node3D:
	var model := Node3D.new()
	model.position.y = 0.022 # (above the words)
	model.name = "Model"
	var lines := PackedVector3Array()
	var of_colour := {}
	for b in option["bodies"]:
		var mesh: Dictionary = b["mesh"]
		var c: Color = colour_of.call(str(b["member_id"]))
		var joined: Dictionary = of_colour.get_or_add(c, {"places": PackedVector3Array(), "normals": PackedVector3Array()})
		joined["places"].append_array(mesh["places"])
		joined["normals"].append_array(mesh["normals"])
		lines.append_array(mesh["lines"])
	for c in of_colour:
		var n := MeshInstance3D.new()
		n.mesh = MembersView.surface(of_colour[c]["places"], of_colour[c]["normals"])
		n.material_override = MembersView.material(c)
		model.add_child(n)
	var edges := MeshInstance3D.new()
	edges.mesh = MembersView.line_surface(lines)
	edges.material_override = MembersView.material(Look.EDGE, true)
	model.add_child(edges)
	for n in model.get_children(): # (it turns about its middle)
		n.position = -_middle
	return model


func follow(slab: Vector2, turned: Basis) -> void:
	## Each frame: over the back edge, the models as the part is `turned` (in the table's frame), and a little further, so that no member hides one behind it.
	transform = Transform3D(Basis.IDENTITY, Vector3(0.0, Look.ROW_HEIGHT, -slab.y * 0.5))
	_turn_models(turned)


func stand(at: Transform3D, part: Basis) -> void:
	## Each frame, for a joint that was opened in the world: at that place in the world, the models as the `part` is turned there.
	global_transform = at
	_turn_models(at.basis.inverse() * part)


func _turn_models(turned: Basis) -> void:
	for p in plates:
		(p["model"] as Node3D).basis = (Look.CORNER_TILT * turned.orthonormalized()).scaled(Vector3.ONE * _scale)


func set_chosen(index: int) -> void:
	if index != chosen:
		chosen = index
		_paint()


func under(origin: Vector3, dir: Vector3) -> Dictionary:
	## {index, distance} of the plate the laser is on, or {}. It lights.
	var found := {}
	if visible:
		for i in plates.size():
			var node: Node3D = plates[i]["node"]
			var face := node.global_transform * Transform3D(Basis.IDENTITY, Vector3(0.0, 0.0, -Look.CORNER_SIZE * 0.5))
			var to_face := face.affine_inverse()
			var o := to_face * origin
			var d := to_face.basis * dir
			if absf(d.z) < 1e-6 or -o.z / d.z < 0.0:
				continue
			var at := o + d * (-o.z / d.z)
			var away := origin.distance_to(face * at)
			if absf(at.x) <= Look.PLATE.x * 0.5 and absf(at.y) <= Look.PLATE.y * 0.5 and away < Look.PLATE_REACH:
				found = {"index": i, "distance": away}
	hover(found.get("index", -1))
	return found


func hover(index: int) -> void:
	if index != hovered:
		hovered = index
		_paint()


func _paint() -> void:
	for i in plates.size():
		(plates[i]["plate"] as StandardMaterial3D).albedo_color = Look.PLATE_CHOSEN if i == chosen else (Look.PLATE_HOVERED if i == hovered else Look.PLATE_COLOUR)
		(plates[i]["node"] as Node3D).scale = Vector3.ONE * (1.06 if i == hovered else 1.0)
