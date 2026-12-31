extends RefCounted
## The sections the server knows (`GET /document/sections`), and the outline of one for its drawing. A section CHOICE is {section, material}, as frame_state.gd has it.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const METALS := ["Steel", "Stainless steel", "Aluminium"] ## in the order they are offered

var families: Array = []
var materials := {} ## id -> as it is stored with a section


func _init(json: Dictionary = {}) -> void:
	families = json.get("families", [])
	for m in json.get("materials", []):
		materials[m["id"]] = {"material_id": m["id"], "name": m["name"], "density_g_cm3": float(m["density_g_cm3"])}


func family(id: String) -> Dictionary:
	for f in families:
		if f["id"] == id:
			return f
	return {}


static func metal_of(of: Dictionary) -> String:
	## By what it is usually sold in.
	var usual := "" if of.get("materials", []).is_empty() else str(of["materials"][0])
	return METALS[1] if usual.contains("stainless") else (METALS[2] if usual.contains("alumin") else METALS[0])


func of_metal(metal: String) -> Array:
	return families.filter(func(f: Dictionary) -> bool: return metal_of(f) == metal)


static func common_first(of: Dictionary) -> Array:
	## The common sizes, then the others. Some families have none that is more common than another.
	var sizes: Array = of.get("sizes", [])
	return sizes.filter(func(s: Dictionary) -> bool: return s.get("common", false)) + sizes.filter(func(s: Dictionary) -> bool: return not s.get("common", false))


func materials_of(of: Dictionary) -> Array:
	return of.get("materials", []).filter(func(id: String) -> bool: return materials.has(id)).map(func(id: String) -> Dictionary: return materials[id])


static func section_of(of: Dictionary, size: Dictionary) -> Dictionary:
	return {"key": size["name"], "family": of["id"], "name": size["name"], "standard": str(of.get("standard", "")), "shape": of["shape"], "dims": size["dims"], "source": "catalogue", "outline": null}


func choice(of: Dictionary, size: Dictionary, material: Variant = null) -> Dictionary:
	## Of a size, in the usual material of its family when none is told or the family is not sold in that.
	var sold := materials_of(of)
	var found := sold.find_custom(func(m: Dictionary) -> bool: return material is Dictionary and m["material_id"] == material.get("material_id"))
	return {"section": section_of(of, size), "material": sold[maxi(found, 0)] if not sold.is_empty() else null}


func size_of(section: Dictionary) -> Dictionary:
	## The size that a section is of the catalogue, unless it was typed or has been changed since.
	if section.get("source") == "catalogue":
		for s in family(section["family"]).get("sizes", []):
			if s["name"] == section["name"] and FrameState.same_json(s["dims"], section["dims"]):
				return s
	return {}


func next_size(from: Dictionary, by: int) -> Dictionary:
	## The choice with the size after (`by` 1) or before (-1) in its family; {} when there is none.
	var size := size_of(from.get("section", {}))
	if size.is_empty():
		return {}
	var of := family(from["section"]["family"])
	var at: int = of["sizes"].find(size) + by
	return {} if at < 0 or at >= of["sizes"].size() else {"section": section_of(of, of["sizes"][at]), "material": from.get("material")}


# --- An outline --------------------------------------------------------------------------------

static func mm_text(value: float) -> String:
	## Without needless zeros.
	var text := "%.3f" % value
	return text.rstrip("0").rstrip(".")


static func walls_text(dims: Dictionary) -> String:
	var words := []
	for one in [["t", "t = "], ["tw", "web "], ["tf", "flange "], ["ro", "r = "], ["r", "r = "], ["r1", "r = "]]:
		if FrameState.number(dims.get(one[0])) > 0.0:
			words.append(one[1] + mm_text(dims[one[0]]))
	return "   ".join(words)


static func point(v: Variant) -> Vector2:
	return Vector2(v[0], v[1]) if v is Array and v.size() == 2 else Vector2.ZERO


static func outline_of_own(section: Dictionary) -> Dictionary:
	## An own section has its outline with it: as the server answers the outline of one in the catalogue, but for what it weighs.
	var own: Variant = section.get("outline")
	if not own is Dictionary or own.get("loops", []).is_empty():
		return {}
	var origin := point(own.get("origin"))
	var box := Rect2(point(own["loops"][0][0]["start"]), Vector2.ZERO)
	for loop in own["loops"]:
		for p in polygon(loop):
			box = box.expand(p)
	var middle := box.get_center()
	var anchors := {}
	for n in 9:
		var at := Vector2(box.position.x + box.size.x * (n % 3) / 2.0, box.end.y - box.size.y * (n / 3) / 2.0)
		anchors[str(n + 1)] = [at.x, at.y]
	anchors["origin"] = [origin.x, origin.y]
	return {"loops": own["loops"], "anchors": anchors, "middle": [middle.x, middle.y]}


static func arc_points(start: Vector2, mid: Vector2, end: Vector2) -> PackedVector2Array:
	## The arc from start over mid to end; the straight line if the three are in one.
	var a := mid - start
	var b := end - start
	var d := 2.0 * a.cross(b)
	if absf(d) < 1e-6:
		return [start, end]
	var centre := start + Vector2(b.y * a.length_squared() - a.y * b.length_squared(), a.x * b.length_squared() - b.x * a.length_squared()) / d
	var from := (start - centre).angle()
	# Counterclockwise when the middle comes before the end that way round.
	var to_end := fposmod((end - centre).angle() - from, TAU)
	var sweep := to_end if fposmod((mid - centre).angle() - from, TAU) < to_end else to_end - TAU
	var out := PackedVector2Array()
	for i in 13:
		out.append(centre + Vector2.from_angle(from + sweep * i / 12.0) * start.distance_to(centre))
	return out


static func polygon(loop: Array) -> PackedVector2Array:
	var out := PackedVector2Array()
	for piece in loop:
		var points := PackedVector2Array([point(piece["start"])]) if piece.get("mid") == null else arc_points(point(piece["start"]), point(piece["mid"]), point(piece["end"]))
		if piece.get("mid") != null:
			points.resize(points.size() - 1) # (the next piece begins there)
		out.append_array(points)
	return out


static func corners(outline: Dictionary) -> Array:
	## The corners of a section as it would be without its rounded ones, inside and out: where a line can be put besides the nine points.
	var out := []
	var add := func(p: Vector2) -> void:
		if not out.any(func(c: Vector2) -> bool: return c.distance_to(p) < 0.05):
			out.append(p)
	for loop in outline["loops"]:
		var n: int = loop.size()
		for i in n:
			var piece: Dictionary = loop[i]
			var before: Dictionary = loop[(i + n - 1) % n]
			var after: Dictionary = loop[(i + 1) % n]
			var ahead := point(after["end"]) - point(after["start"])
			if piece.get("mid") != null:
				if n < 3 or before.get("mid") != null or after.get("mid") != null:
					continue
				# Rounded, between two straight sides: where these would meet.
				var way := point(before["end"]) - point(before["start"])
				if absf(way.cross(ahead)) > 1e-6 * way.length() * ahead.length():
					add.call(point(before["start"]) + way * ((point(after["start"]) - point(before["start"])).cross(ahead) / way.cross(ahead)))
			elif after.get("mid") == null:
				var way := point(piece["end"]) - point(piece["start"])
				if absf(way.cross(ahead)) > 1e-6 * way.length() * ahead.length():
					add.call(point(piece["end"]))
	return out


static func anchor_at(outline: Dictionary, anchor: Variant) -> Vector2:
	return point(outline["anchors"].get(str(anchor)))


static func places(outline: Dictionary, with_corners := true) -> Array:
	## Every place a line can be put with one pull: {anchor, shift, at}, `at` in the section's own axes. `with_corners` false for several members of different sections,
	## for which a corner of one means nothing.
	var out := []
	for n in range(1, 10):
		if outline["anchors"].has(str(n)):
			out.append({"anchor": n, "shift": Vector2.ZERO, "at": anchor_at(outline, n)})
	for own in ["centroid", "origin"]:
		if outline["anchors"].has(own) and not out.any(func(p: Dictionary) -> bool: return p["at"].distance_to(anchor_at(outline, own)) < 0.05):
			out.append({"anchor": own, "shift": Vector2.ZERO, "at": anchor_at(outline, own)})
	if with_corners:
		var middle := anchor_at(outline, 5)
		for c in corners(outline):
			if not out.any(func(p: Dictionary) -> bool: return p["at"].distance_to(c) < 0.05):
				out.append({"anchor": 5, "shift": middle - c, "at": c})
	return out
