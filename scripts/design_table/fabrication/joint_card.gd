extends RefCounted
## What the panel and the small models say and do about the joint in focus. DIDSA-CAD's `client/lib/fabrication/joint_card.dart` without its widgets: table_frame.gd
## makes one when a joint is chosen, and gives it each newer layout.

signal loaded ## the ways to make it are here, or why they are not

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")
const Run := preload("res://scripts/design_table/fabrication/frame_run.gd")
const Look := preload("res://scripts/design_table/fabrication/look.gd")
const Sections := preload("res://scripts/design_table/fabrication/sections.gd")

var run: Run
var layout: FrameLayout
var joint: Dictionary
var options: Array = [] ## as the server answered them, each `bodies` with its mesh
var loading := false
var error := ""
var also_others := false ## every change is made to the joints like this one, too
var like: Array = []

var _options_of := {} ## the answer the options go with
var _asked := {} ## the answer they were asked for with
var _asks := 0


func _init(of_run: Run) -> void:
	run = of_run


func show(with: FrameLayout, its: Dictionary) -> void:
	## The joint as it is now. The ways to make it are asked for when the frame has changed.
	var other := joint.is_empty() or not FrameLayout.same_ends(joint["ends"], its["ends"])
	if not other and is_same(layout.answer, with.answer):
		layout = with
		return
	layout = with
	joint = its
	like = layout.like(joint)
	if other:
		options = []
		also_others = false
	load_options()


func load_options() -> void:
	_asks += 1
	var mine := _asks
	loading = true
	error = ""
	_asked = layout.answer
	var r: Dictionary = await run.api.joint_options(run.part_id, str(layout.answer["id"]), joint["ends"])
	if mine != _asks or run.ended:
		return
	loading = false
	if r["ok"]:
		options = r["value"]
		_options_of = _asked
	else:
		error = r["words"]
	loaded.emit()


func choice() -> Dictionary:
	return run.state.choice_for(joint["ends"])


func now() -> int:
	## Which of the options the corner is made as: as chosen last, also while the server is still at it. -1 while that is not known.
	var built := options.find_custom(func(o: Dictionary) -> bool: return o.get("chosen", false))
	var chosen := choice()
	if chosen.is_empty() or is_same(_options_of, run.answer) and run.state.same(FrameState.new(run.answer["state"])):
		return built
	var order: Variant = chosen.get("order")
	if order == null: # of the mitres of two, the one for the same two
		var same_ends := options.find_custom(func(o: Dictionary) -> bool: return o["kind"] == chosen["kind"] and FrameLayout.same_ends(o.get("ends", []), chosen["ends"]))
		if same_ends >= 0:
			return same_ends
	var exact := options.find_custom(func(o: Dictionary) -> bool: return o["kind"] == chosen["kind"] and (order == null or o.get("order") == null or o["order"] == order))
	var alike := options.find_custom(func(o: Dictionary) -> bool: return o["kind"] == chosen["kind"])
	return exact if exact >= 0 else (alike if alike >= 0 else built)


func _now() -> Dictionary:
	var i := now()
	return options[i] if i >= 0 else {}


func kind() -> String:
	return str(_now().get("kind", choice().get("kind", joint["kind"])))


func order() -> Array:
	## Who runs through first, as chosen last. What was chosen may name members that have gone since, and not know one that came.
	var built: Variant = _now().get("order") if not _now().is_empty() else null
	built = joint.get("order") if built == null else built
	built = [] if built == null else built
	var chosen: Variant = choice().get("order")
	if not chosen is Array:
		return built
	var here := FrameLayout.members_of(joint)
	return chosen.filter(here.has) + built.filter(func(id: String) -> bool: return here.has(id) and not chosen.has(id))


func words_of(option: Dictionary) -> String:
	return layout.kind_words(joint, option["kind"], option.get("order"), option.get("ends", []))


func title() -> String:
	return "Joint of %d members" % FrameLayout.members_of(joint).size()


func about() -> String:
	return layout.kind_words(joint, kind(), order(), _now().get("ends", choice().get("ends", []))) + ("" if joint.get("chosen", false) or not choice().is_empty() else ", the usual way")


func colour_of(piece: String) -> Color:
	## The colour of a body of a picture. A bent piece can be named after a line that ends elsewhere, and a line that others cut makes several.
	var members := FrameLayout.members_of(joint)
	var at := members.find(piece)
	if at < 0:
		var lines := layout.line_ids_of(piece if layout.has_member(piece) else piece.get_slice("_", 0))
		at = members.find_custom(lines.has)
	return Look.OF_JOINT[maxi(at, 0) % Look.OF_JOINT.size()]


# --- Changing it -----------------------------------------------------------------------------

func _apply(made: Dictionary, step: Variant = null) -> void:
	run.change(FrameLayout.apply(run.state, joint, made, like if also_others else []), step)


func take(index: int) -> void:
	if index < 0 or index >= options.size() or index == now() or run.closing:
		return
	var o: Dictionary = options[index]
	var was := choice()
	var radius: Variant = was.get("radius") if o["kind"] == "bend" and was.get("kind") == "bend" else null
	_apply(FrameState.joint_choice(o["ends"] if not o.get("ends", []).is_empty() else joint["ends"], o["kind"], o.get("order"), radius, was.get("gap")))


func _as_choice() -> Dictionary:
	## The joint as it is, as a choice: what a change of its order, radius or gap goes on from.
	var made := _now()
	var was := choice()
	if not was.is_empty() and (made.is_empty() or made["kind"] == was["kind"]):
		return was
	return FrameState.joint_choice(made["ends"] if not made.get("ends", []).is_empty() else joint["ends"], made.get("kind", joint["kind"]), made.get("order", joint.get("order")))


func set_one(key: String, value: Variant) -> void:
	## "radius" or "gap", in mm; null for the usual one.
	var next := _as_choice().duplicate()
	next[key] = value
	_apply(next, key)


func put_first(member: String) -> void:
	## This member runs through first, the others after it as they were.
	var next := order()
	next.erase(member)
	next.push_front(member)
	# An end that came after the choice is to count in it, too.
	var ends: Array = _as_choice()["ends"].duplicate()
	for e in joint["ends"]:
		if next.has(FrameState.member_of_end(e)) and not ends.has(e):
			ends.append(e)
	var made := _as_choice().duplicate()
	made.merge({"ends": ends, "order": next}, true)
	_apply(made)


func set_also_others(on: bool) -> void:
	also_others = on
	if on:
		_apply(_as_choice())


func make_usual() -> void:
	var next := run.state.without_joint(joint["ends"])
	if also_others:
		for other in like:
			next = next.without_joint(other["joint"]["ends"])
	run.change(next)


# --- The panel ---------------------------------------------------------------------------------

func rows() -> Array:
	var open := not run.closing
	var out := []
	if error != "" and options.is_empty():
		out.append({"id": "joint_retry", "text": "Try again", "group": "Ways to make it"})
	var at := now()
	for i in options.size():
		out.append({"id": "joint:%d" % i, "text": words_of(options[i]), "toggle": true, "held": true, "per_row": 2, "group": "Ways to make it", "pressed": i == at, "disabled": not open})
	if options.is_empty() and loading:
		out.append({"id": "joint_wait", "text": "Looking at the ways to make it...", "wide": true, "disabled": true, "group": "Ways to make it"})
	var through := order()
	if kind() == "through" and through.size() > 2:
		for i in through.size():
			out.append({"id": "first:%s" % through[i], "text": "%d.  %s" % [i + 1, layout.member_words(through[i])], "wide": true, "disabled": not open or i == 0, "group": "Who runs through first (press one)"})
	var its := choice()
	if kind() == "bend":
		var usual: Variant = joint.get("radius")
		out.append({"id": "joint_radius", "group": "Its sizes", "text": "Radius: %s" % (Sections.mm_text(its["radius"]) if its.get("radius") != null else ("usual" if usual == null else "%s (usual)" % Sections.mm_text(snappedf(usual, 0.1)))), "disabled": not open})
	elif kind() != "open":
		out.append({"id": "joint_gap", "group": "Its sizes", "text": "Gap: %s" % (Sections.mm_text(its["gap"]) if its.get("gap") != null else "%s (the frame's)" % Sections.mm_text(run.state.gap())), "disabled": not open or its.is_empty() and at < 0})
	if not its.is_empty():
		out.append({"id": "joint_usual", "text": "The usual way", "group": "Its sizes", "disabled": not open})
	if not like.is_empty():
		out.append({"id": "joint_like", "toggle": true, "per_row": 1, "group": "The others", "pressed": also_others, "disabled": not open or at < 0 and its.is_empty(),
				"text": "Same for the other one like this" if like.size() == 1 else "Same for the %d others like this" % like.size()})
	return out
