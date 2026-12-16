extends RefCounted
## O5b (DIDSA-CAD docs/origin-scope.md sections 3, 8 and 10): the part Origin's point and axes, hit-tested by hand. The Origin has no collider (it would shield the
## part and a thin line is a poor target for a physics ray), so the ray is tested against the origin point (a ball) and the three axis segments here, the way
## plane_markers.gd tests its squares. Pure maths in the part's own frame (millimetres); the callers say how far a miss may be (a reach in metres turned into the
## frame's millimetres by their own scale). origin_axes.gd draws what this picks; `wire_ref()` is what a pick is on the wire.

const ITEMS := ["origin", "x", "y", "z"] ## the ids of the point and the axes (tree keys `K#point:origin`, `K#axis:x`; AxisRef `fixed_axis`; MeasureEntityRef `origin_item`)
const AXES := ["x", "y", "z"]
const DIRECTIONS := {"x": Vector3(1, 0, 0), "y": Vector3(0, 1, 0), "z": Vector3(0, 0, 1)}
const LABELS := {"origin": "Origin point", "x": "X axis", "y": "Y axis", "z": "Z axis", "XY": "XY plane", "XZ": "XZ plane", "YZ": "YZ plane"}
const PLANES := ["XY", "XZ", "YZ"] ## the ids a plane reference names (`fixed_plane`); the tree's own keys spell them in lower case (`plane:xy`)


static func hit(ray_origin: Vector3, ray_dir: Vector3, length: float, point_reach: float, axis_reach: float) -> Dictionary:
	## The origin item the ray meets, in the part's frame: {item, miss, along, point} or {} when it meets none. `point_reach` / `axis_reach` are how far the ray may pass from the point /
	## an axis and still hit (the same unit as `length`); `miss` is how far it did pass; `along` how far along the (unit) ray the item's nearest spot is; `point` that spot.
	## The point wins whenever the ray is inside its reach (the three axes meet there: without this the point could never be picked); else the axis the ray passes nearest.
	if ray_dir.length() < 0.000001 or length <= 0.0:
		return {}
	var d := ray_dir.normalized()
	var to_point := -ray_origin
	var along_point := to_point.dot(d)
	if along_point > 0.0:
		var miss_point := (ray_origin + d * along_point).length()
		if miss_point <= point_reach:
			return {"item": "origin", "miss": miss_point, "along": along_point, "point": Vector3.ZERO}
	var best := {}
	for axis in AXES:
		var found := _segment(ray_origin, d, DIRECTIONS[axis] as Vector3, length)
		if found.is_empty() or float(found["miss"]) > axis_reach:
			continue
		if best.is_empty() or float(found["miss"]) < float(best["miss"]):
			best = found
			best["item"] = axis
	return best


static func _segment(o: Vector3, d: Vector3, axis_dir: Vector3, length: float) -> Dictionary:
	## The closest approach of the ray o + s d (s >= 0, d unit) to the segment axis_dir * u (0 <= u <= length): {miss, along, point}, {} when the ray points away.
	## Solving |o + s d - u a|^2 for the two infinite lines gives u = a.o + s (d.a); the segment's end is then clamped and the ray's own nearest spot found again.
	var b := d.dot(axis_dir)
	var denom := 1.0 - b * b
	var aw := axis_dir.dot(o)
	var u := 0.0
	if denom >= 0.000001: # (a ray parallel to the axis has no one nearest spot: its start's shadow on the axis will do)
		var s_inf := (b * aw - d.dot(o)) / denom
		u = aw + s_inf * b
	else:
		u = aw
	u = clampf(u, 0.0, length)
	var on_axis := axis_dir * u
	var s := (on_axis - o).dot(d)
	if s <= 0.0:
		return {}
	return {"miss": (o + d * s - on_axis).length(), "along": s, "point": on_axis}


static func wire_ref(item: String) -> Dictionary:
	## The wire reference of an origin item (docs/origin-scope.md section 3): {point_ref: {fixed_point}}, {axis_ref: {fixed_axis}} or {plane_ref: {fixed_plane}} ({} for an id that is none).
	if item == "origin":
		return {"point_ref": {"fixed_point": "origin"}}
	if item in AXES:
		return {"axis_ref": {"fixed_axis": item}}
	if item in PLANES:
		return {"plane_ref": {"fixed_plane": item}}
	return {}


static func measure_item(item: String) -> String:
	## `MeasureEntityRef.origin_item`: `origin`, `x` / `y` / `z`, `XY` / `XZ` / `YZ`.
	return item if (item == "origin" or item in AXES or item in PLANES) else ""


static func item_of_key(key: String) -> String:
	## The origin item an assembly tree row key names (`K#point:origin`, `K#axis:z`, `K#plane:xz`), or "" for any other key. The plane ids come back upper case (`XZ`).
	var at := key.rfind("#")
	if at < 0:
		return ""
	var tail := key.substr(at + 1)
	if tail == "point:origin":
		return "origin"
	if tail.begins_with("axis:") and tail.substr(5) in AXES:
		return tail.substr(5)
	if tail.begins_with("plane:") and tail.substr(6).to_upper() in PLANES:
		return tail.substr(6).to_upper()
	return ""


static func owner_of_key(key: String) -> String:
	## The occurrence path a row key's Origin item belongs to: the key before the last `#` ("" is the assembly's own Origin, the root's).
	var at := key.rfind("#")
	return key.substr(0, at) if at >= 0 else ""


static func mate_to_origin_refusal(fixed: bool, occurrence_id: String, in_relax: bool) -> String:
	## Pure - why Mate to origin is not offered for this occurrence, or "" (docs/origin-scope.md section 8, owner decision D1; the same words in the tree's bar and the mates tool). A grounded
	## component says to Float it first (the first component stays grounded: nothing is mated automatically); the backend mates a top-level occurrence only (not one inside a
	## sub-assembly, not a pattern copy); and while Relax all mates is on nothing is solved.
	if occurrence_id == "":
		return "the assembly itself is the origin"
	if fixed:
		return "grounded: Float it first"
	if occurrence_id.contains("/"):
		return "only a part placed in this assembly, not one inside a sub-assembly"
	if occurrence_id.contains("#pattern:"):
		return "a pattern copy follows its source: mate the source"
	if in_relax:
		return "Relax all mates is on: turn it off first"
	return ""
