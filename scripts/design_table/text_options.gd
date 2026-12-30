extends RefCounted
## What the Text tool, and a placed text picked in Select, offer in the Properties panel: the option list table_props_window.gd lays out, and what a
## press or a typed value changes. `values` are a Text's fields as the backend names them (sketch_session.gd TEXT_DEFAULTS) plus `content`;
## `fonts` is what GET /sketch/text-fonts answered ([{name, group, bold, italic}], in the order to show them; empty until it has).

const BuildTree := preload("res://scripts/design_table/build_tree.gd")

const ALIGNS := {"left": "Left", "center": "Centre", "right": "Right"}
const VERTICAL_ALIGNS := {"baseline": "Baseline", "top": "Top", "middle": "Middle", "bottom": "Bottom"}
const FONT_GROUPS := {"simple": "Simple", "technical": "Technical", "decorative": "Decorative"}
## option id -> the field it types, the button's words, the keypad's title, and the least and most the backend takes
const NUMBERS := {
	"text_size": {"field": "size", "label": "Height %s mm", "title": "Height of a capital letter (mm)", "min": 0.001, "max": 100000.0},
	"text_rot": {"field": "rotation_degrees", "label": "Turn %s deg", "title": "Turn the text (degrees, negative the other way)", "min": -INF, "max": INF},
	"text_letter": {"field": "letter_spacing", "label": "Letter gap %s%%", "title": "Room after each letter (% of the height, -50 to 500)", "min": -50.0, "max": 500.0},
	"text_line": {"field": "line_spacing", "label": "Line gap %s x", "title": "Line spacing (0.5 to 5)", "min": 0.5, "max": 5.0},
}


static func font_row(fonts: Array, name: String) -> Dictionary:
	for f in fonts:
		if str(f.get("name", "")) == name:
			return f
	return {}


static func options(values: Dictionary, fonts: Array) -> Array:
	var content := str(values.get("content", ""))
	var list: Array = [
		{"id": "text_edit", "text": "Text: %s" % (content.replace("\n", " / ") if content != "" else "type it"), "wide": true, "group": "Text"},
		{"id": "text_font", "text": "Font: %s" % str(values["font"]), "wide": true, "disabled": fonts.is_empty(), "group": "Text"},
	]
	var font := font_row(fonts, str(values["font"]))
	if bool(font.get("bold", false)):
		list.append({"id": "text_bold", "text": "Bold", "toggle": true, "held": true, "pressed": bool(values["bold"]), "group": "Text"})
	if bool(font.get("italic", false)):
		list.append({"id": "text_italic", "text": "Italic", "toggle": true, "held": true, "pressed": bool(values["italic"]), "group": "Text"})
	for a in ALIGNS:
		list.append({"id": "text_align:" + a, "text": ALIGNS[a], "toggle": true, "held": true, "pressed": str(values["align"]) == a, "per_row": 3, "group": "Align"})
	for a in VERTICAL_ALIGNS:
		list.append({"id": "text_valign:" + a, "text": VERTICAL_ALIGNS[a], "toggle": true, "held": true, "pressed": str(values["vertical_align"]) == a, "per_row": 4, "group": "Anchor height"})
	for id in NUMBERS:
		list.append({"id": id, "text": str(NUMBERS[id]["label"]) % BuildTree.number(float(values[NUMBERS[id]["field"]])), "group": "Size and spacing"})
	list.append({"id": "text_mirror", "text": "Mirrored", "toggle": true, "held": true, "pressed": bool(values["mirrored"]), "group": "Size and spacing"})
	return list


static func font_list(values: Dictionary, fonts: Array) -> Array:
	## The fonts to choose from, under their groups, with the way back first.
	var list: Array = [{"id": "text_font_back", "text": "Back", "wide": true}]
	for f in fonts:
		var name := str(f.get("name", ""))
		var group := str(f.get("group", ""))
		list.append({"id": "font:" + name, "text": name, "toggle": true, "held": true, "pressed": str(values["font"]) == name, "per_row": 2, "group": FONT_GROUPS.get(group, group)})
	return list


static func change_for(option_id: String, values: Dictionary, fonts: Array) -> Dictionary:
	## The fields a press on `option_id` changes ({} for one that changes nothing by itself).
	match option_id:
		"text_bold":
			return {"bold": not bool(values["bold"])}
		"text_italic":
			return {"italic": not bool(values["italic"])}
		"text_mirror":
			return {"mirrored": not bool(values["mirrored"])}
	if option_id.begins_with("text_align:"):
		return {"align": option_id.substr(11)}
	if option_id.begins_with("text_valign:"):
		return {"vertical_align": option_id.substr(12)}
	if option_id.begins_with("font:"):
		var font := font_row(fonts, option_id.substr(5))
		if font.is_empty():
			return {}
		# a font without the cut that is on has it switched off with the same change (the backend refuses the two together)
		return {"font": str(font["name"]), "bold": bool(values["bold"]) and bool(font.get("bold", false)), "italic": bool(values["italic"]) and bool(font.get("italic", false))}
	return {}


static func typed(option_id: String, text: String) -> Dictionary:
	## What was typed for a number option: {ok, change, message}.
	var row: Dictionary = NUMBERS[option_id]
	var cleaned := text.strip_edges()
	var value := cleaned.to_float()
	if not cleaned.is_valid_float() or not is_finite(value) or value < float(row["min"]) or value > float(row["max"]):
		var range := "Enter a number." if not is_finite(float(row["min"])) else "Enter a number from %s to %s." % [str(row["min"]).trim_suffix(".0"), str(row["max"]).trim_suffix(".0")]
		return {"ok": false, "change": {}, "message": range}
	return {"ok": true, "change": {row["field"]: value}, "message": ""}
