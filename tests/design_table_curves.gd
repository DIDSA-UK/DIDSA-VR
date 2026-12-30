extends SceneTree
## The Ellipse, Ellipse Arc, Spline and Text sketch tools (Phase 6.6) at the session level, fake backend. Taps become the right create bodies (the ellipse's short radius is the
## third tap's distance off the long axis, clamped to the long radius; the arc's start / end are parametric angles); a spline waits for Finish and refuses fewer than two points;
## Text refuses empty content and sends content and every field; its fonts are the server's, asked once for each server; a placed text picked in Select
## is changed by PATCH (with Undo, and its outlines fetched again); one Undo step each (the delete of that entity, or the old values). Ingest: the entity lists are read from the export, their
## outlines are sampled (an ellipse's extremes, an arc's half, a spline's through-points), the laser's nearest search finds them (a point wins over a curve), Select's menu offers
## Construction and Delete for them, Delete and Construction use the right routes, an ellipse's Dimension offers major / minor radius from its constraints.
## Run: "$GODOT" --headless --path . --script res://tests/design_table_curves.gd  (see tests/README.md)

const Rig := preload("res://tests/helpers/table_rig.gd")
const SketchSelection := preload("res://scripts/design_table/sketch_selection.gd")
const SketchSession := preload("res://scripts/design_table/sketch_session.gd")


func post(rig, suffix: String) -> Array:
	var all: Array = rig.fake.calls.filter(func(c): return String(c[0]).begins_with("POST /sketch/sketches/") and String(c[0]).ends_with(suffix))
	return all.back() if not all.is_empty() else []


func _initialize() -> void:
	var rig = Rig.new()
	await rig.boot(self)
	var ed = rig.ed
	var table = rig.table
	await rig.draw_rectangle()
	var s = ed.session
	# --- Ellipse
	table.manager.activate("ellipse")
	await s.tap({"uv": Vector2(0, 0)})
	await s.tap({"uv": Vector2(20, 0)})
	var r: Dictionary = await s.tap({"uv": Vector2(3, 8)})
	var e := post(rig, "/ellipses")
	print("SMOKE three taps make one ellipse: centre, major point, minor radius 8 (the third tap's distance off the long axis): ", r["done"] and not e.is_empty() and absf(float(e[1]["minor_radius"]) - 8.0) < 0.001 and e[1].has("center_point_id") and e[1].has("major_point_id"), " ", e)
	print("SMOKE ...one Undo step deletes it: ", s.undo_label() == "ellipse")
	await s.tap({"uv": Vector2(0, 0)})
	await s.tap({"uv": Vector2(10, 0)})
	await s.tap({"uv": Vector2(0, 99)})
	e = post(rig, "/ellipses")
	print("SMOKE a short radius bigger than the long one is clamped to it: ", absf(float(e[1]["minor_radius"]) - 10.0) < 0.001, " ", e[1]["minor_radius"])
	# --- Ellipse arc
	table.manager.activate("ellipse_arc")
	await s.tap({"uv": Vector2(0, 0)})
	await s.tap({"uv": Vector2(20, 0)})
	await s.tap({"uv": Vector2(0, 10)})
	await s.tap({"uv": Vector2(20, 0)})
	r = await s.tap({"uv": Vector2(-20, 0)})
	var a := post(rig, "/ellipse-arcs")
	print("SMOKE five taps make an ellipse arc with parametric start 0 and end pi (right end to left end): ", r["done"] and not a.is_empty() and absf(float(a[1]["start_angle"])) < 0.001 and absf(float(a[1]["end_angle"]) - PI) < 0.001 and absf(float(a[1]["minor_radius"]) - 10.0) < 0.001, " ", a)
	# --- Spline
	table.manager.activate("spline")
	await s.tap({"uv": Vector2(0, 0)})
	var refused: Dictionary = await s.finish_spline()
	print("SMOKE one point is not a spline: ", not refused["ok"] and post(rig, "/splines").is_empty())
	await s.tap({"uv": Vector2(20, 15)})
	await s.tap({"uv": Vector2(40, 0)})
	ed._update_options()
	print("SMOKE taps only collect (the panel's Finish counts three): ", s.pending.size() == 3 and post(rig, "/splines").is_empty() and table.props.option_button("finish_spline").text.contains("3") and not table.props.option_button("finish_spline").disabled)
	var done: Dictionary = await s.finish_spline()
	var sp := post(rig, "/splines")
	print("SMOKE Finish posts the three through-points in order, once: ", done["ok"] and sp[1]["through_point_ids"].size() == 3 and s.pending.is_empty() and s.undo_label() == "spline")
	# --- Text
	table.manager.activate("text")
	await rig.frames(2)
	var fake = rig.fake
	print("SMOKE Text's panel shows the words, the font, the cuts it has, both alignments and the numbers: ", table.props.option_ids() == ["text_edit", "text_font", "text_bold", "text_italic", "text_align:left", "text_align:center", "text_align:right", "text_valign:baseline", "text_valign:top", "text_valign:middle", "text_valign:bottom", "text_size", "text_rot", "text_letter", "text_line", "text_mirror"], " ", table.props.option_ids())
	print("SMOKE ...with the tool's instructions still above them: ", table.props.tip_text().contains("pick where it goes"), " ", table.props.tip_text())
	var on_already: Button = table.props.option_button("text_align:left")
	on_already.set_pressed_no_signal(false) # what a real press does to a toggle before it says it was pressed
	on_already.pressed.emit()
	await rig.frames(2)
	print("SMOKE pressing the alignment that is already on leaves it lit: ", table.props.option_button("text_align:left").button_pressed)
	r = await s.tap({"uv": Vector2(5, 5)})
	print("SMOKE placing with nothing typed is refused, and says why: ", not r["ok"] and String(r["message"]).contains("Type the text") and post(rig, "/texts").is_empty())
	# the words are typed on the full keyboard (letters), not the number pad
	await ed.on_option("text_edit")
	var keyboard = rig.main._keyboard
	print("SMOKE the words are typed on the full keyboard: ", keyboard.current_mode() == "full")
	for key in ["H", "E", "L", "L", "O", "OK"]:
		keyboard._key_pressed(key)
	await rig.frames(2)
	print("SMOKE ...and kept for the next tap, shown on the Text button: ", s.text_content == "HELLO" and table.props.option_button("text_edit").text == "Text: HELLO")
	await ed.on_option("text_font")
	print("SMOKE Font shows a list to choose from, grouped, with a way back: ", table.props.option_ids() == ["text_font_back", "font:Open Sans", "font:Roboto", "font:Rajdhani", "font:Bungee"] and table.props.option_button("font:Open Sans").button_pressed, " ", table.props.option_ids())
	await ed.on_option("text_font_back")
	print("SMOKE ...Back leaves the font as it was: ", table.props.option_ids()[0] == "text_edit" and ed.text_style["font"] == "Open Sans")
	await ed.on_option("text_bold")
	await ed.on_option("text_italic")
	await ed.on_option("text_font")
	await ed.on_option("font:Rajdhani")
	print("SMOKE a font with no italic switches it off and hides it, and keeps bold: ", ed.text_style["bold"] and not ed.text_style["italic"] and table.props.option_button("text_italic") == null and table.props.option_button("text_bold") != null)
	await ed.on_option("text_font")
	await ed.on_option("font:Bungee")
	print("SMOKE ...one with neither has no Bold or Italic button: ", not ed.text_style["bold"] and table.props.option_button("text_bold") == null and table.props.option_button("text_italic") == null)
	await ed.on_option("text_font")
	await ed.on_option("font:Roboto")
	await ed.on_option("text_bold")
	await ed.on_option("text_italic")
	await ed.on_option("text_align:center")
	await ed.on_option("text_valign:middle")
	await ed.on_option("text_mirror")
	ed.option_typed("text_size", "12")
	ed.option_typed("text_rot", "-30")
	ed.option_typed("text_letter", "-10")
	ed.option_typed("text_line", "1.5")
	ed.option_typed("text_line", "9")
	ed.option_typed("text_size", "0")
	print("SMOKE a value the backend would refuse is refused here, and says the range: ", ed.text_style["line_spacing"] == 1.5 and ed.text_style["size"] == 12.0 and table.status().contains("from 0.001 to 100000"), " ", table.status())
	r = await s.tap({"uv": Vector2(5, 5)})
	var t := post(rig, "/texts")
	var sent: Dictionary = (t[1] as Dictionary).duplicate()
	sent.erase("anchor_point_id")
	print("SMOKE a tap posts the text with every field: ", r["done"] and t[1].has("anchor_point_id") and sent == {"content": "HELLO", "font": "Roboto", "bold": true, "italic": true, "size": 12.0, "align": "center", "vertical_align": "middle", "letter_spacing": -10.0, "line_spacing": 1.5, "mirrored": true, "rotation_degrees": -30.0}, " ", t)
	var asks: int = fake.calls.filter(func(c): return String(c[0]) == "GET /sketch/text-fonts").size()
	print("SMOKE the fonts were asked for once: ", asks == 1, " ", asks)
	# --- A placed text is changed
	var tid: String = s.texts.keys()[0]
	table.manager.activate(ed.SELECT_TOOL)
	s.clear_selection()
	await s.select({"kind": "text", "id": tid})
	await rig.frames(2)
	print("SMOKE one text picked in Select shows its values, and Select's own menu under them: ", table.props.option_button("text_edit").text == "Text: HELLO" and table.props.option_button("text_size").text == "Height 12 mm" and table.props.option_button("text_bold").button_pressed and table.props.option_button("text_align:center").button_pressed and table.props.option_button("delete") != null, " ", table.props.option_ids())
	var previews := func() -> int: return fake.calls.filter(func(c): return String(c[0]).ends_with("/texts/" + tid + "/preview")).size()
	var before: int = previews.call()
	var drawn: int = s.text_drawn
	fake.calls.clear()
	await ed.on_option("text_bold")
	var sent_patches: Array = fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH"))
	print("SMOKE Bold patches only what changed, and the text stays picked: ", sent_patches.size() == 1 and String(sent_patches[0][0]).ends_with("/texts/" + tid) and sent_patches[0][1] == {"bold": false} and not s.texts[tid]["bold"] and s.selection.size() == 1 and not table.props.option_button("text_bold").button_pressed, " ", sent_patches)
	print("SMOKE ...and its outlines are asked for again: ", previews.call() == 1 and before >= 1 and s.text_drawn == drawn + 1)
	print("SMOKE ...the Text tool's next text is not changed with it: ", ed.text_style["bold"])
	await ed.undo()
	sent_patches = fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH"))
	print("SMOKE Undo patches the old value back, and the outlines follow: ", sent_patches.back()[1] == {"bold": true} and s.texts[tid]["bold"] and previews.call() == 2, " ", sent_patches.back())
	await s.select({"kind": "text", "id": tid})
	fake.calls.clear()
	await ed.on_option("text_align:center")
	print("SMOKE pressing what is already on sends nothing: ", fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH")).is_empty())
	s.busy = true
	await ed.on_option("text_bold")
	s.busy = false
	print("SMOKE a change while the sketch is still saving is not sent, and says so: ", fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH")).is_empty() and table.status() == ed.BUSY_NOTE and table.props.option_button("text_bold").button_pressed, " ", table.status())
	await ed.on_option("text_edit")
	keyboard._key_pressed("OK")
	await rig.frames(2)
	print("SMOKE OK on the untouched words sends nothing: ", fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH")).is_empty())
	s.texts[tid]["content"] = "ONE\nTWO"
	s.changed.emit()
	await ed.on_option("text_edit")
	print("SMOKE several lines are shown with a mark between them: ", table.props.option_button("text_edit").text == "Text: ONE / TWO")
	keyboard._key_pressed("OK")
	await rig.frames(2)
	print("SMOKE ...and OK leaves them as they are: ", fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH")).is_empty())
	await ed.on_option("text_edit")
	for key in ["N", "E", "W", "OK"]:
		keyboard._key_pressed(key)
	await rig.frames(3)
	sent_patches = fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH"))
	print("SMOKE typing new words patches them: ", sent_patches.size() == 1 and sent_patches[0][1] == {"content": "NEW"}, " ", sent_patches)
	fake.calls.clear()
	await ed.on_option("text_size")
	keyboard._key_pressed("2")
	keyboard._key_pressed("0")
	keyboard._key_pressed("OK")
	await rig.frames(3)
	sent_patches = fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH"))
	print("SMOKE a height typed on the number pad patches it: ", sent_patches.size() == 1 and sent_patches[0][1] == {"size": 20.0}, " ", sent_patches)
	for kept in fake.entities:
		if str(kept["id"]) == tid:
			kept["content"] = "日" # (a text out of a file may hold characters no font here has)
	await ed.on_option("text_font")
	await ed.on_option("font:Open Sans")
	print("SMOKE a character the font has not is named in the backend's words, and nothing changes: ", table.status() == "Couldn't change that text: This font has no 日." and s.texts[tid]["font"] == "Roboto", " ", table.status())
	await s.refresh() # the sketch now reads the characters out of the file
	await s.change_text(tid, {"content": "X"})
	await ed.undo()
	print("SMOKE an Undo the backend refuses (old words out of a file) says so: ", table.status() == "Couldn't put the old text back: This font has no 日.", " ", table.status())
	table.manager.activate("text")
	s.text_content = "日"
	r = await s.tap({"uv": Vector2(30, 30)})
	print("SMOKE ...and on placing too: ", not r["ok"] and r["message"] == "Couldn't make that text: This font has no 日.", " ", r["message"])
	s.text_content = "HELLO"
	fake.backend_url = "fake://two"
	fake.text_fonts = [{"name": "Lato", "group": "simple", "bold": true, "italic": true}]
	ed._update_options()
	await rig.frames(3)
	await ed.on_option("text_font")
	print("SMOKE another server is asked for its own fonts: ", table.props.option_ids() == ["text_font_back", "font:Lato"], " ", table.props.option_ids())
	await ed.on_option("text_font_back")
	# a sketch the part already has, reopened: the tap posts what the panel shows, not the defaults
	ed.end_sketch()
	await rig.frames(2)
	fake.feature_rows = {"PART_BOX": [{"type": "sketch", "id": "skOld", "sketch_id": "s9", "plane_feature_id": null, "locked": false, "has_lost_reference": false, "resolved_frame_origin": [0, 0, 0], "resolved_x_axis": [1, 0, 0], "resolved_y_axis": [0, 1, 0], "resolved_normal": [0, 0, 1]}]}
	table.seat(rig.box)
	table.build.clear()
	await table.build.reload()
	await rig.settle(func() -> bool: return table.build.features.size() == 1)
	var reopened: bool = await ed.reopen_sketch("skOld")
	s = ed.session
	s.text_content = "AGAIN"
	table.manager.activate("text")
	await s.tap({"uv": Vector2(2, 2)})
	t = post(rig, "/texts")
	print("SMOKE a reopened sketch places text as the panel shows it: ", reopened and t[1]["content"] == "AGAIN" and t[1]["font"] == ed.text_style["font"] and t[1]["mirrored"] == true and t[1]["size"] == 12.0, " ", t[1])
	# --- A text that follows a curve (made in the flat app) is drawn again when the curve changes, also when its anchor stays where it is
	var texts_were: Array = fake.entities.duplicate()
	fake.points.merge({"pc": Vector2(0, 0), "pr": Vector2(50, 0), "pa": Vector2(0, 50)}, true)
	fake.entities.append({"type": "circle", "id": "PC", "center_point_id": "pc", "radius_point_id": "pr"})
	var on_curve := {"type": "text", "id": "PT", "anchor_point_id": "pa", "content": "HI", "path_entity_ids": ["PC"], "path_reversed": false, "path_spread": false}
	fake.entities.append(on_curve)
	await s.refresh(true)
	var asked := func() -> int:
		var times: int = fake.calls.filter(func(c): return String(c[0]).ends_with("/texts/PT/preview")).size()
		fake.calls.clear()
		return times
	print("SMOKE a text on a curve: its outlines are fetched once: ", asked.call() == 1)
	await s.refresh(true)
	print("SMOKE ...and not again while nothing changes: ", asked.call() == 0)
	fake.points["pr"] = Vector2(60, 0)
	await s.refresh(false)
	print("SMOKE ...again when only the circle changes, as after a dimension edit: ", asked.call() == 1)
	on_curve["path_reversed"] = true
	await s.refresh(true)
	print("SMOKE ...and when it is reversed: ", asked.call() == 1)
	on_curve["path_entity_ids"] = []
	await s.refresh(true)
	print("SMOKE ...and when it follows nothing any more: ", asked.call() == 1)
	fake.points["pa"] = Vector2(0, 45)
	await s.refresh(false)
	print("SMOKE a straight text is drawn again where its anchor was dragged to: ", asked.call() == 1)
	fake.entities = texts_were
	for id in ["pc", "pr", "pa"]:
		fake.points.erase(id)
	s.points = {"c": Vector2(0, 0), "ma": Vector2(20, 0), "mi": Vector2(0, 10), "es": Vector2(20, 0), "ee": Vector2(-20, 0), "p1": Vector2(0, 0), "p2": Vector2(20, 15), "p3": Vector2(40, 0), "an": Vector2(30, -20)}
	s._ingest_entities({"entities": [
		{"type": "ellipse", "id": "E1", "center_point_id": "c", "major_point_id": "ma", "minor_point_id": "mi", "major_constraint_id": "KM", "minor_constraint_id": "KN"},
		{"type": "ellipse_arc", "id": "A1", "center_point_id": "c", "major_point_id": "ma", "minor_point_id": "mi", "start_point_id": "es", "end_point_id": "ee"},
		{"type": "spline", "id": "S1", "through_point_ids": ["p1", "p2", "p3"], "control_point_ids": []},
		{"type": "text", "id": "T1", "anchor_point_id": "an", "content": "HI", "font": "Roboto", "size": 10.0, "rotation_degrees": 0.0}]})
	var el: Array = s.outline_of("ellipse", "E1")
	var ys: Array = el.map(func(p): return p.y)
	print("SMOKE the ellipse's outline spans its radii: ", el.size() > 20 and absf(ys.max() - 10.0) < 0.01 and absf(ys.min() + 10.0) < 0.01)
	var arc: Array = s.outline_of("ellipse_arc", "A1")
	print("SMOKE the arc's outline is the upper half (right end to left end, through +y): ", arc.size() > 10 and arc.all(func(p): return p.y > -0.001) and absf(arc.map(func(p): return p.y).max() - 10.0) < 0.05 and arc[0].distance_to(Vector2(20, 0)) < 0.01)
	var spl: Array = s.outline_of("spline", "S1")
	print("SMOKE the spline's outline runs from its first through-point to its last: ", spl.size() > 16 and spl[0].distance_to(Vector2(0, 0)) < 0.01 and spl[spl.size() - 1].distance_to(Vector2(40, 0)) < 0.01 and absf(spl.map(func(p): return p.y).max() - 15.0) < 5.0)
	s.text_outlines["T1"] = [[Vector2(30, -20), Vector2(35, -20), Vector2(35, -12), Vector2(30, -12)]]
	var kinds := {"E1": [Vector2(14.14, 7.07), "ellipse"], "A1": [Vector2(14.14, 7.07), "ellipse_arc"], "S1": [spl[spl.size() / 4], "spline"], "T1": [Vector2(32, -20), "text"]}
	s.ellipse_arcs.erase("A1") # the arc and the ellipse share a rim: look them up separately
	var found := true
	for id in ["E1", "S1", "T1"]:
		var hit: Dictionary = s.nearest_entity(kinds[id][0], 1.0)
		found = found and hit.get("kind", "") == kinds[id][1] and hit.get("id", "") == id
		if hit.get("id", "") != id:
			print("  (miss) ", id, " ", kinds[id][0], " -> ", hit)
	print("SMOKE the laser's nearest search finds the ellipse, the spline and the text: ", found)
	print("SMOKE ...a point beats a curve through it (the ellipse's major point): ", s.nearest_entity(Vector2(20, 0.4), 1.0).get("kind", "") == "point")
	var menu: Array = SketchSelection.options([{"kind": "ellipse", "id": "E1"}, {"kind": "text", "id": "T1"}], s, [])
	print("SMOKE Select's menu for them offers Construction and Delete: ", menu.any(func(o): return o["id"] == "construction") and menu.any(func(o): return o["id"] == "delete"))
	s.selection = [{"kind": "ellipse", "id": "E1"}, {"kind": "spline", "id": "S1"}, {"kind": "text", "id": "T1"}]
	rig.fake.calls.clear()
	await s.delete_selection()
	var deletes: Array = rig.fake.calls.filter(func(c): return String(c[0]).begins_with("DELETE")).map(func(c): return String(c[0]).get_slice("/", 4) + "/" + String(c[0]).get_slice("/", 5))
	print("SMOKE Delete uses each kind's own route: ", deletes == ["ellipses/E1", "splines/S1", "texts/T1"], " ", deletes)
	s.points = {"c": Vector2(0, 0), "ma": Vector2(20, 0), "mi": Vector2(0, 10), "an": Vector2(30, -20)} # (a delete refreshes from the fake, which has none of these)
	s.selection = [{"kind": "ellipse", "id": "E1"}, {"kind": "text", "id": "T1"}]
	s.ellipses["E1"] = {"c": "c", "ma": "ma", "mi": "mi", "km": "KM", "kn": "KN", "construction": false}
	s.texts["T1"] = {"anchor": "an", "content": "HI", "font": "Roboto", "size": 10.0, "rot": 0.0, "construction": false}
	rig.fake.calls.clear()
	await s.toggle_construction()
	var patches: Array = rig.fake.calls.filter(func(c): return String(c[0]).begins_with("PATCH")).map(func(c): return String(c[0]).get_slice("/", 4))
	print("SMOKE Construction PATCHes each kind's own route: ", patches == ["ellipses", "texts"], " ", patches)
	s.points = {"c": Vector2(0, 0), "ma": Vector2(20, 0), "mi": Vector2(0, 10)} # (the refresh after the toggle emptied them again)
	s.ellipses["E1"] = {"c": "c", "ma": "ma", "mi": "mi", "km": "KM", "kn": "KN", "construction": false}
	s.selection.clear()
	s.set_tool("dimension")
	await s.select({"kind": "ellipse", "id": "E1"})
	print("SMOKE Dimension on an ellipse offers both axes, radius and diameter, major first (patching its two size constraints): ", s.ghosts.map(func(g): return g["key"]) == ["majorradius", "majordiameter", "minorradius", "minordiameter"] and absf(float(s.ghost("majorradius")["value"]) - 20.0) < 0.001 and s.ghost("minorradius")["apply"]["patch_id"] == "KN" and absf(float(s.ghost("minordiameter")["value"]) - 20.0) < 0.001 and s.ghost("minordiameter")["apply"]["factor"] == 0.5)
	# --- Delete cascades like the flat app: constraints first, then what is built on a deleted point
	s.points = {"a": Vector2(0, 0), "b": Vector2(10, 0), "c": Vector2(10, 10)}
	s.lines = {"L1": {"a": "a", "b": "b", "construction": false}, "L2": {"a": "b", "b": "c", "construction": false}}
	s.circles.clear()
	s.arcs.clear()
	s.ellipses.clear()
	s.ellipse_arcs.clear()
	s.splines.clear()
	s.texts.clear()
	s.shapes.clear()
	s.constraints = {"H1": {"id": "H1", "type": "horizontal", "line_id": "L1"}, "D1": {"id": "D1", "type": "distance", "point_a_id": "b", "point_b_id": "c"}, "X": {"id": "X", "type": "vertical", "line_id": "L2"}}
	s.selection = [{"kind": "line", "id": "L1"}]
	var plan: Dictionary = s.delete_cascade()
	print("SMOKE deleting a line takes the constraints that name it (its Horizontal), not the others: ", plan["constraints"] == ["H1"] and plan["entities"]["line"] == ["L1"] and plan["points"].is_empty(), " ", plan)
	s.selection = [{"kind": "point", "id": "b"}]
	plan = s.delete_cascade()
	print("SMOKE deleting a point takes both lines on it and every constraint on the point or those lines, and says so: ", plan["entities"]["line"].size() == 2 and plan["constraints"].size() == 3 and String(plan["extra"]).contains("2 line") and String(plan["extra"]).contains("3 constraint"), " ", plan)
	s.shapes = {"R": {"kind": "rectangle", "point_ids": ["a", "b", "c", "d"], "own_point_ids": ["a", "b", "c", "d"]}}
	s.selection = [{"kind": "line", "id": "L1"}]
	plan = s.delete_cascade()
	print("SMOKE cutting one line out of a rectangle collapses it to plain lines instead of deleting the whole: ", plan["collapse"] == [{"kind": "rectangle", "id": "R"}] and plan["remove_shapes"].is_empty(), " ", plan)
	s.points["d"] = Vector2(0, 10)
	s.lines["L3"] = {"a": "c", "b": "d", "construction": false}
	s.lines["L4"] = {"a": "d", "b": "a", "construction": false}
	s.selection = [{"kind": "line", "id": "L1"}, {"kind": "line", "id": "L2"}, {"kind": "line", "id": "L3"}, {"kind": "line", "id": "L4"}]
	plan = s.delete_cascade()
	print("SMOKE taking all four sides deletes the rectangle whole: ", plan["remove_shapes"] == [{"kind": "rectangle", "id": "R"}] and plan["collapse"].is_empty(), " ", plan)
	s.shapes.clear()
	s.selection = [{"kind": "line", "id": "L1"}]
	rig.fake.calls.clear()
	await s.delete_selection()
	var order: Array = rig.fake.calls.filter(func(c): return String(c[0]).begins_with("DELETE")).map(func(c): return String(c[0]).get_slice("/", 4))
	print("SMOKE Delete sends the constraint's delete before the line's: ", order.size() >= 2 and order[0] == "constraints" and order[1] == "lines", " ", order)
	quit()
