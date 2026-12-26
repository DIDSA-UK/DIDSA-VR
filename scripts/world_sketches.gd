extends RefCounted
## The sketches of a part in the WORLD and in Assembly Rooms (DIDSA-CAD docs/3d-sketch-worker-briefs.md, brief G4): their lines come with the glb
## (`include_sketches=true`) and show on the part as one mesh. An instance of this is what one part has drawn, shared by every copy
## of the part (its node's meta KEY); the rest are static functions over the part nodes.
##
## A part WITHOUT A BODY but with something drawn is a part like any other: a MeshInstance3D with an empty mesh, `blank` true, whose place and size come from its lines
## (hidden_bodies.gd asks here), and it is gripped and pointed at by any of its lines: what is empty between them is not a target, so a hand reaches through a frame. Which parts show their sketches is one choice for all (`choice`, the wrist tablet's Display page), and `own` for one part (its row in the
## assembly tree), which counts first. A sketch that is saved hidden, or that a feature has used up, never shows here: the server marks both `hidden`.

const Strokes := preload("res://scripts/design_table/sketch3d/strokes.gd")
const ClipGlobals := preload("res://scripts/clip_globals.gd")
const LineShader := preload("res://shaders/world_sketch.gdshader")

enum Choice { NO_BODY, ALL, NONE }
const CHOICE_NAMES: Array[String] = ["Where there is no body", "All", "None"]

const KEY := "sketches" ## meta on a part node: one of these
const LIGHTS := "sketch_lights" ## meta on a part node: {who: Color}, what its lines are lit with
const CHILD := "SketchLines" ## the part's child that draws them

# How it looks and feels. World metres, GUESSED: to be tried on a headset.
const LINE_WIDTH := 0.0011 ## half of a closed sketch on the table (sketch3d/feel.gd AT_REST_WIDTH)
const LINE_WIDTH_PER_METRE := 0.0011 ## ...and never thinner than this for each metre away
const LINE_COLOUR := Color(0.36, 0.60, 0.78)
const GRIP_REACH := 0.03 ## a hand takes a line this near
const LASER_REACH_AT_HAND := 0.006 ## the laser takes a line that it passes this near, at the hand...
const LASER_REACH_PER_METRE := 0.012 ## ...and this much more for each metre away
const LASER_REACH_MOST := 0.06
const BODY_WINS := 0.001 ## a line has to be this much nearer than a body to be taken before it
const LIGHT_ORDER := ["select", "hover", "aim", "tree"] ## which light counts when there are more: `who` begins with one of these

static var choice: int = Choice.NO_BODY
static var own := {} ## a part's place (`place_key`) -> bool: "Show sketches" / "Hide sketches" for that part alone
static var _material: ShaderMaterial

var rows: Array = [] ## {id, is_3d, hidden, lines: [PackedVector3Array]}, in the part's own frame (mm)
var _made := {} ## what was worked out from the rows: {true / false (only what may show): {lines, boxes, box, mesh}}


# --- what one part has drawn ------------------------------------------------------------------------------------------------------------------------------------

static func from_json(json_rows: Array) -> RefCounted:
	var out = new()
	for r in json_rows:
		var lines: Array = []
		for flat in r.get("lines", []):
			var line := PackedVector3Array()
			for i in range(0, (flat as Array).size() - 2, 3):
				line.append(Vector3(float(flat[i]), float(flat[i + 1]), float(flat[i + 2])))
			if line.size() > 1:
				lines.append(line)
		if not lines.is_empty():
			out.rows.append({"id": str(r.get("feature_id", "")), "is_3d": bool(r.get("is_3d", false)), "hidden": bool(r.get("hidden", false)), "lines": lines})
	return out if not out.rows.is_empty() else null


static func sets_in(gltf_json: Dictionary) -> Dictionary:
	## {part_id: what it has drawn} of a glb's own json. Empty from a server that does not know `include_sketches`.
	var extras = gltf_json.get("extras", {})
	var given = extras.get("sketches", {}) if extras is Dictionary else {}
	var out := {}
	if given is Dictionary:
		for part_id in given:
			var one = from_json(given[part_id])
			if one != null:
				out[str(part_id)] = one
	return out


static func json_of(glb: PackedByteArray) -> Dictionary:
	## The json of a glb, without making a scene of it.
	if glb.size() < 20 or glb.decode_u32(0) != 0x46546C67 or glb.decode_u32(16) != 0x4E4F534A or glb.size() < 20 + glb.decode_u32(12):
		return {}
	var parsed = JSON.parse_string(glb.slice(20, 20 + glb.decode_u32(12)).get_string_from_utf8())
	return parsed if parsed is Dictionary else {}


static func root_set(gltf_json: Dictionary) -> RefCounted:
	## What the part that a glb was asked for has drawn itself (not the parts placed in it), or null.
	for node in gltf_json.get("nodes", []):
		var extras: Dictionary = node.get("extras", {})
		if extras.has("part_id") and str(extras.get("instance_path", "")) == "" and str(extras.get("occurrence_id", "")) == "":
			return sets_in(gltf_json).get(str(extras["part_id"]))
	return null


func has_visible() -> bool:
	return rows.any(func(r: Dictionary) -> bool: return not r["hidden"])


func lines_of(everything := false) -> Array:
	return _of(everything)["lines"]


func box(everything := false) -> AABB:
	return _of(everything)["box"]


func mesh(everything := false) -> ArrayMesh:
	## One surface for all of it. (Made when it is first drawn.)
	var of := _of(everything)
	if of["mesh"] == null and not (of["lines"] as Array).is_empty():
		var strokes := Strokes.new()
		for line in of["lines"]:
			strokes.path(line, LINE_COLOUR, LINE_WIDTH)
		var holder := MeshInstance3D.new()
		strokes.put_in(holder)
		of["mesh"] = holder.mesh
		holder.free()
	return of["mesh"]


func _of(everything: bool) -> Dictionary:
	if not _made.has(everything):
		var lines: Array = []
		var boxes: Array = []
		var whole := AABB()
		for r in rows:
			if r["hidden"] and not everything:
				continue
			for line in r["lines"]:
				var around := AABB(line[0], Vector3.ZERO)
				for p in line:
					around = around.expand(p)
				whole = around if lines.is_empty() else whole.merge(around)
				lines.append(line)
				boxes.append(around)
		_made[everything] = {"lines": lines, "boxes": boxes, "box": whole, "mesh": null}
	return _made[everything]


# --- which parts show theirs -----------------------------------------------------------------------------------------------------------------------------------------

static func of_part(part: Node) -> RefCounted:
	return part.get_meta(KEY) if part != null and part.has_meta(KEY) else null


static func has_faces(part: Node) -> bool:
	## The part has a body (that is not hidden): something to collide with, to paint and to measure.
	return part is MeshInstance3D and (part as MeshInstance3D).mesh != null and (part as MeshInstance3D).mesh.get_surface_count() > 0


static func only_sketches(part: Node) -> bool:
	return of_part(part) != null and bool(part.get_meta("blank", false))


static func place_key(part: Node) -> String:
	## The same placed part, also after its model was read again. (A new part has no path yet; at the top level it is its occurrence.)
	return "%s|%s" % [part.get_meta("room_part_id", ""), part.get_meta("instance_path", part.get_meta("occurrence_id", ""))]


static func wanted(part: Node) -> bool:
	## The choice for this part, whether it has anything to show or not.
	var mine = own.get(place_key(part))
	if mine != null:
		return mine
	return choice == Choice.ALL or choice == Choice.NO_BODY and bool(part.get_meta("blank", false))


static func shown(part: Node) -> bool:
	## The part's lines are drawn (as far as the part is): they are framed and counted in its size.
	var drawn := of_part(part)
	return drawn != null and drawn.has_visible() and wanted(part)


static func is_target(part: Node) -> bool:
	## A hand or a laser can take the part by its lines: only where there is no body. A part with a body is taken by the body, whatever is drawn beside it.
	return only_sketches(part) and shown(part)


static func may_show(part: Node) -> bool:
	var drawn := of_part(part)
	return drawn != null and drawn.has_visible()


static func put(part: Node, drawn: RefCounted) -> void:
	if drawn != null:
		part.set_meta(KEY, drawn)
	elif part.has_meta(KEY):
		part.remove_meta(KEY)


static func refresh(part: MeshInstance3D) -> void:
	## Draws the part's lines, or takes them away. (view_modes.gd calls it for every part that is new, changed, or whose look is chosen again.)
	var lines := part.get_node_or_null(CHILD) as MeshInstance3D
	if not shown(part):
		if lines != null:
			part.remove_child(lines)
			lines.free()
		return
	if lines == null:
		lines = Strokes.node(CHILD, line_material())
		part.add_child(lines)
	lines.mesh = of_part(part).mesh()
	_put_light(part, lines)


static func line_material() -> ShaderMaterial:
	if _material == null:
		_material = material_in(LINE_COLOUR)
	return _material


static func material_in(colour: Color, per_metre := LINE_WIDTH_PER_METRE) -> ShaderMaterial:
	ClipGlobals.ensure()
	var m := ShaderMaterial.new()
	m.shader = LineShader
	m.set_shader_parameter("line_colour", colour)
	m.set_shader_parameter("width", LINE_WIDTH)
	m.set_shader_parameter("per_metre", per_metre)
	return m


static func picture(part: MeshInstance3D, with: Material) -> MeshInstance3D:
	## The lines for a stand-in of the part (a ghost, a thumbnail): what it shows, or all of it when it shows nothing. null when there are none to draw.
	var drawn := of_part(part)
	if drawn == null or has_faces(part) and not shown(part):
		return null
	var node := Strokes.node("Sketches", with)
	node.mesh = drawn.mesh(not shown(part))
	return node


static func light(part: Node, who: String, colour: Variant) -> void:
	## The whole part lights up: a body by an overlay, lines by this. `colour` null: `who` puts its light out.
	if not is_instance_valid(part) or of_part(part) == null and not part.has_meta(LIGHTS):
		return
	var lights: Dictionary = part.get_meta(LIGHTS, {})
	if colour == null:
		lights.erase(who)
	else:
		lights[who] = colour
	part.set_meta(LIGHTS, lights)
	var lines := part.get_node_or_null(CHILD) as MeshInstance3D
	if lines != null:
		_put_light(part, lines)


static func light_of(part: Node) -> Color:
	var lights: Dictionary = part.get_meta(LIGHTS, {})
	for kind in LIGHT_ORDER:
		for who in lights:
			if str(who).begins_with(kind):
				return Color(lights[who], 1.0)
	return Color(0, 0, 0, 0)


static func _put_light(part: Node, lines: MeshInstance3D) -> void:
	lines.set_instance_shader_parameter("light", light_of(part))


# --- taking a line ----------------------------------------------------------------------------------------------------------------------------------------------------

static func nearest_to_point(part: MeshInstance3D, at: Vector3, reach := GRIP_REACH, seen := Callable()) -> Dictionary:
	## The place on the part's lines nearest a hand: {point, distance}, {} if none is within `reach`. `seen(part, point)`: whether that place is not cut away.
	var scale := part.global_transform.basis.get_scale().x
	if not is_target(part) or scale <= 0.0:
		return {}
	var here := part.global_transform.affine_inverse() * at
	var of: Dictionary = of_part(part)._of(false)
	var best := reach / scale
	var out := {}
	for i in (of["lines"] as Array).size():
		if not (of["boxes"][i] as AABB).grow(best).has_point(here):
			continue
		var line: PackedVector3Array = of["lines"][i]
		for k in range(1, line.size()):
			var p := Geometry3D.get_closest_point_to_segment(here, line[k - 1], line[k])
			var d := p.distance_to(here)
			if d <= best and (not seen.is_valid() or seen.call(part, part.global_transform * p)):
				best = d
				out = {"point": part.global_transform * p, "distance": d * scale}
	return out


static func laser_reach(distance: float) -> float:
	return minf(LASER_REACH_AT_HAND + LASER_REACH_PER_METRE * distance, LASER_REACH_MOST)


static func under_laser(parts: Array, origin: Vector3, direction: Vector3, most: float, seen := Callable()) -> Dictionary:
	## The line the laser passes nearest, for how far off it is: {part, point (on the line), distance (along the laser), off, face_index: -1}, or {}.
	var best := 1.0 # shares of the reach
	var out := {}
	for part in parts:
		if not (part is MeshInstance3D) or not is_target(part):
			continue
		var to_local: Transform3D = part.global_transform.affine_inverse()
		var scale: float = part.global_transform.basis.get_scale().x
		var from := to_local * origin
		var to := to_local * (origin + direction * most)
		var ahead := (to - from).normalized()
		var end := from.distance_to(to)
		var room := LASER_REACH_MOST / scale
		var of: Dictionary = of_part(part)._of(false)
		if (of["box"] as AABB).grow(room).intersects_segment(from, to) == null:
			continue
		for i in (of["lines"] as Array).size():
			if (of["boxes"][i] as AABB).grow(room).intersects_segment(from, to) == null:
				continue
			var line: PackedVector3Array = of["lines"][i]
			for k in range(1, line.size()):
				var a := line[k - 1]
				var b := line[k]
				var past_a := (a - from).dot(ahead) - end
				var past_b := (b - from).dot(ahead) - end
				if past_a > 0.0 and past_b > 0.0:
					continue # (past the end: behind the body the laser stops at)
				if past_a > 0.0:
					a = a.lerp(b, past_a / (past_a - past_b)) # (only the piece before it)
				elif past_b > 0.0:
					b = b.lerp(a, past_b / (past_b - past_a))
				var pair := Geometry3D.get_closest_points_between_segments(from, to, a, b)
				var along := pair[0].distance_to(from) * scale
				var off := pair[0].distance_to(pair[1]) * scale
				var share := off / laser_reach(along)
				if share < best and (not seen.is_valid() or seen.call(part, part.global_transform * pair[1])):
					best = share
					out = {"part": part, "point": part.global_transform * pair[1], "distance": along, "off": off, "face_index": -1, "normal": -direction}
	return out
