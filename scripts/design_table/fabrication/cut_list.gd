extends RefCounted
## What `POST /document/parts/{id}/cut-list` answers, in words: the rows of the cut list window. As the app's `cut_list.dart`.

const Sections := preload("res://scripts/design_table/fabrication/sections.gd")

var json: Dictionary


func _init(of: Dictionary) -> void:
	json = of


func items() -> Array:
	return json["items"]


func bars() -> Array:
	return json["bars"]


func too_long() -> Array:
	return json.get("too_long", [])


func piece_count() -> int:
	return items().reduce(func(sum: int, i: Dictionary) -> int: return sum + int(i["quantity"]), 0)


static func of_words(of: Dictionary) -> String:
	## "SHS 50x50x3, S235JRH Steel".
	return ", ".join([str(of.get("section", "")), str(of.get("material", ""))].filter(func(w: String) -> bool: return w != ""))


static func one_place(value: float) -> String:
	return ("%.1f" % value).trim_suffix(".0")


static func end_words(end: Dictionary) -> String:
	## "square", "45° mitre"; the angle is how far the cut is from square.
	var cut := str(end.get("cut", "square"))
	if cut == "square":
		return "square"
	var several := cut == "compound"
	var words := "several cuts" if several else cut
	var angle := float(end.get("angle_deg", 0.0))
	return words if angle < 0.05 else "%s°%s %s" % [one_place(angle), "," if several else "", words]


static func ends_words(item: Dictionary) -> String:
	## Both ends, once if they are cut alike.
	var words: Array = item.get("ends", []).map(end_words)
	if words.is_empty():
		return ""
	return "both ends %s" % words[0] if words.all(func(w: String) -> bool: return w == words[0]) else " / ".join(words)


static func whole(body_id: String) -> String:
	## A body that a later cut made of a member (`<feature>#<member>#0`) is still that member.
	return "#".join(body_id.split("#").slice(0, 2))


func item_of(body_id: String) -> Dictionary:
	## The item that a body is one of, or {}.
	for i in items():
		if i.get("body_ids", []).has(body_id):
			return i
	for i in items():
		if i.get("body_ids", []).any(func(id: String) -> bool: return whole(id) == whole(body_id)):
			return i
	return {}


func item(number: int) -> Dictionary:
	for i in items():
		if int(i["item"]) == number:
			return i
	return {}


func totals_words() -> String:
	## "12 pieces, 8.4 m, 36.2 kg".
	var t: Dictionary = json["totals"]
	var n := piece_count()
	return "%d %s  ·  %s m  ·  %s" % [n, "piece" if n == 1 else "pieces", "%.2f" % (float(t["length_mm"]) / 1000.0), "mass not known" if t.get("mass_kg") == null else "%.1f kg" % float(t["mass_kg"])]


func bars_words() -> String:
	var t: Dictionary = json["totals"]
	var n := int(t["bars"])
	var least := int(t["least_bars"])
	return "%d %s%s" % [n, "bar" if n == 1 else "bars", " (it can not be done with fewer)" if n == least and n > 0 else (" (%d at the very least)" % least if least < n else "")]


static func bar_words(bar: Dictionary) -> String:
	## "2 × 6000 mm: 3 × 1500 (item 1), 700 (item 4)", and what is left.
	var pieces := []
	for p in bar["pieces"]:
		if not pieces.is_empty() and int(pieces[-1]["item"]) == int(p["item"]) and pieces[-1]["length_mm"] == p["length_mm"]:
			pieces[-1]["n"] += 1
		else:
			pieces.append({"item": p["item"], "length_mm": p["length_mm"], "n": 1})
	var words := pieces.map(func(p: Dictionary) -> String: return "%s%s (item %d)" % ["%d × " % p["n"] if p["n"] > 1 else "", one_place(float(p["length_mm"])), int(p["item"])])
	return "%d × %s mm: %s. Left over %s" % [int(bar["quantity"]), Sections.mm_text(float(bar["stock_mm"])), ", ".join(words), one_place(float(bar["offcut_mm"]))]


func not_counted() -> Array:
	return json.get("not_counted", [])
