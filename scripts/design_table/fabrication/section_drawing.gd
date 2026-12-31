extends Control
## A section as it is seen from the end its line runs to, with where the line runs in it. With `places` a pull near one of them puts the line there.

signal placed(place: Dictionary)

const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const Look := preload("res://scripts/design_table/fabrication/look.gd")
const FILL := Color(0.55, 0.62, 0.70)
const RIM := Color(0.92, 0.95, 0.98)
const CATCH := 44.0 ## px: how near a place the pull must be

var outline := {}
var choice := {} ## what is chosen for the member (frame_state.gd)
var places: Array = []
var back := Color(0.08, 0.09, 0.11) ## what a hole shows
var words := "" ## in place of a drawing


func _init() -> void:
	clip_contents = true
	resized.connect(queue_redraw)


func show_section(its: Dictionary, chosen := {}, with_places := []) -> void:
	outline = its
	choice = chosen
	places = with_places
	words = ""
	queue_redraw()


func say(text: String) -> void:
	outline = {}
	words = text
	queue_redraw()


func _to_view() -> Transform2D:
	## The section's mm to pixels: mirrored and turned as the member is, its box in the middle.
	var turned := Transform2D(-deg_to_rad(FrameState.turn_of(choice)), Vector2.ZERO) * Transform2D(Vector2(-1.0 if FrameState.mirrored(choice) else 1.0, 0.0), Vector2(0.0, -1.0), Vector2.ZERO)
	var box := Rect2()
	var any := false
	for loop in outline["loops"]:
		for p in Sections.polygon(loop):
			var q := turned * p
			box = box.expand(q) if any else Rect2(q, Vector2.ZERO)
			any = true
	var room := size - Vector2.ONE * 44.0
	var by := minf(room.x / maxf(box.size.x, 0.1), room.y / maxf(box.size.y, 0.1))
	return Transform2D(0.0, Vector2.ONE * by, 0.0, size * 0.5 - box.get_center() * by) * turned


func place_at(px: Vector2) -> Dictionary:
	## The place nearest to a pixel of the drawing, or {}.
	var best := {}
	var gap := CATCH
	if not outline.is_empty():
		var view := _to_view()
		for p in places:
			var off := px.distance_to(view * (p["at"] as Vector2))
			if off < gap:
				gap = off
				best = p
	return best


func pixel_of(place: Dictionary) -> Vector2:
	return _to_view() * (place["at"] as Vector2)


func _gui_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_LEFT and not places.is_empty():
		var p := place_at(event.position)
		if not p.is_empty():
			accept_event()
			placed.emit(p)


func _draw() -> void:
	draw_rect(Rect2(Vector2.ZERO, size), back)
	if outline.is_empty():
		draw_string(get_theme_default_font(), Vector2(12, size.y * 0.5), words, HORIZONTAL_ALIGNMENT_CENTER, size.x - 24, 20, RIM)
		return
	var view := _to_view()
	for i in outline["loops"].size():
		var way := view * Sections.polygon(outline["loops"][i])
		if way.size() >= 3:
			draw_colored_polygon(way, back if i > 0 else FILL)
			way.append(way[0])
			draw_polyline(way, RIM, 2.0, true)
	for p in places:
		draw_circle(view * (p["at"] as Vector2), 7.0, RIM)
		draw_circle(view * (p["at"] as Vector2), 4.5, back)
	var line := view * (Sections.anchor_at(outline, FrameState.anchor_of(choice)) - FrameState.shift_of(choice))
	draw_circle(line, 9.0, back)
	draw_circle(line, 7.0, Look.CHOSEN)
