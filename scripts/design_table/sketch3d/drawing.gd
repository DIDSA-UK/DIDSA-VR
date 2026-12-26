extends RefCounted
## Drawing in 3D, step by step: what the trigger, a digit and each button do. As DIDSA-CAD's client/lib/sketch3d/drawing.dart. It knows only an `Aim`; no node, no
## laser, no server. session.gd is its only caller in the app: G2 uses that.
##
## Whatever returns an `Edit` (else null) wants it sent to `/edit`. Lines are there before the server answers, so the next one can be drawn at once: send the edits
## one after another, each when the one before it is answered, and pass every answer to `accepted` or `refused`.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Steps := preload("res://scripts/design_table/sketch3d/steps.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const Kept := preload("res://scripts/design_table/sketch3d/kept.gd")
const Rules := preload("res://scripts/design_table/sketch3d/proposal.gd")
const Preview := preload("res://scripts/design_table/sketch3d/preview.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")

## What the trigger makes. All but DRAW are for one step, and then DRAW is back. PULL and MIRROR are aimed, along an axis; the others only want numbers.
enum Tool { DRAW, PULL, MIRROR, BOX, SPLIT, BEND }
const TOOL_WORDS := ["Draw", "Pull", "Mirror", "Box frame", "Split", "Bend"]
const BOX_NAMES := ["Width", "Depth", "Height"]
const CLICK := "Pull the trigger"
const MOST_BAYS := 200
const MOST_COPIES := 20
const NOTHING_NEW := "Nothing new there: the lines are there already"


## Everything about the drawing that Undo puts back.
class Snapshot:
	var state: State
	var _from: Rules.From
	var _walked: Array
	var _run: Array
	var _first_id := ""
	var _loose: Array
	var _selection: Array
	var _last := ""
	var _on_picked := false
	var _before_run: Array
	var _picks := 0

	func on(another: State) -> Snapshot:
		var s := Snapshot.new()
		for key in ["_from", "_walked", "_run", "_first_id", "_loose", "_selection", "_last", "_on_picked", "_before_run", "_picks"]:
			s.set(key, get(key))
		s.state = another
		return s


## One call to `/edit`. It remembers what to go back to when it is refused or undone.
class Edit:
	var steps: Array
	var moved := {} ## where a drag left the points, id -> place: shown there until the server says where they are
	var chosen := false ## no hand drew it (`change`)
	var guessed := false ## the server may make something else of it than is shown
	var preview := Preview.new() ## what the server will make of it, to show until it has
	var before: Snapshot ## until the edits sent before this one are answered, their answers go in here too
	var _picks := -1 ## for one whose result is selected: which selection it was done with


var state: State
var part := Targets.Part.new() ## what of the part can be caught. The caller keeps it up to date
var starts_at_origin := true ## an empty sketch has only the origin to start from, unless there is a part
var note := "" ## what the last action has to say. Gone with the next move
var tool: Tool = Tool.DRAW
var plane: SketchPlane = null ## null: along the axes
var lock := -1
var snap := true
var infer := true
var copies := 1
var join := true
var feet := true ## Box frame: with the four lines at the bottom
var selection: Array = []: ## ids of lines and points, or else of one relation or size. A finished run is selected
	set(to):
		selection = []
		for id in to:
			if not selection.has(id):
				selection.append(id)
		_picks += 1

var _new_id: Callable
var _from: Rules.From = null
var _walked: Array = [] ## each walk since the last line, [from, to]
var _run: Array = [] ## the lines of the run so far, and its first point: going back to that one closes it
var _first_id := ""
var _loose: Array = [] ## points this run made without a line. Those still without one when it ends are taken away again
var _picks := 0 ## changes with every new selection
var _first_plane: SketchPlane = null ## the first plane `next_plane` turned on: back at it, the next step goes to the axes
var _last := State.ORIGIN ## where the user was drawing last
var _on_picked := false ## a picked plane was turned on between runs, and nothing has been drawn since
var _before_run: Array = [State.ORIGIN, false] ## `_last` and `_on_picked` before this run, for one that comes to nothing
var _other := false
var _pull_from := "" ## the point a pull starts from
var _fresh_copies := true ## the next digit begins the number of copies again
var _signs := [1, 1, -1] ## Box frame: which way it goes from the start along X, Y and Z. Back into the view, as frames are drawn
var _digits: Array = ["", "", ""]
var _field := 0
var _across_up := false
var _latched: Aim = null ## the first direction that was typed for, kept while the aim stays near it
var _latched_from: Variant = null
var _previewed: Array = []
var _waiting: Array = []


func _init(of: State = null, new_id := Callable(), with_origin := true) -> void:
	state = State.new() if of == null else of
	_new_id = new_id if new_id.is_valid() else uuid
	starts_at_origin = with_origin
	if starts_at_origin and state.points.is_empty():
		_start_at(State.ORIGIN)


static func uuid() -> String:
	var b := Crypto.new().generate_random_bytes(16)
	b[6] = b[6] & 0x0f | 0x40
	b[8] = b[8] & 0x3f | 0x80
	var h := b.hex_encode()
	return "%s-%s-%s-%s-%s" % [h.substr(0, 8), h.substr(8, 4), h.substr(12, 4), h.substr(16, 4), h.substr(20)]


func new_id() -> String:
	## An id for something the user makes without drawing it.
	return _new_id.call()


# How it is.

func is_drawing() -> bool:
	## Drawing a run: a line goes on from `base`.
	return tool == Tool.DRAW and _from != null


func start_id() -> String:
	return "" if _from == null else _from.start_id


func base() -> Variant:
	## Where the next piece goes on from, or a pull starts. Null between runs.
	if tool == Tool.PULL:
		return state.place_of(_pull_from)
	return null if _from == null else _from.base


func walked() -> Array:
	return _walked.duplicate()


func has_walked() -> bool:
	return is_drawing() and _from.walked


func selected_lines() -> Array:
	## The lines Pull and Mirror work on.
	return selection.filter(func(id: String) -> bool: return state.line(id) != null)


func _through() -> String:
	## The point the plane goes through between runs. "" for a picked plane, which is where it is until something is drawn on it.
	return "" if _on_picked and plane != null and plane.at != null else _last


func plane_at() -> PackedFloat64Array:
	## Where the plane is drawn.
	if _from != null:
		return _from.base
	var p: Variant = state.place_of(_through()) if _through() != "" else plane.at
	return G.v(0, 0, 0) if p == null else p


func about() -> PackedFloat64Array:
	## The place an aim is measured from.
	var b: Variant = base()
	return plane_at() if b == null else b


func box_signs() -> Array:
	return _signs.duplicate()


# Digits.

func fields() -> int:
	## How many number boxes there are. Pull: the distance and the copies. Box frame: width, depth, height. Split: bays, or the widest they may be.
	match tool:
		Tool.DRAW:
			return 2 if has_two_fields() else 1
		Tool.PULL, Tool.SPLIT:
			return 2
		Tool.MIRROR:
			return 0
		Tool.BOX:
			return 3
	return 1


func field() -> int:
	return _field if fields() > 1 else 0


func digits() -> Array:
	## The number boxes: length and angle, or across and up. On the axes only the first. A tool has its own (`fields`); the copies are in `copies`.
	return _digits.slice(0, 3 if tool == Tool.BOX else 2)


func has_digits() -> bool:
	return _digits.any(func(d: String) -> bool: return d != "")


func has_two_fields() -> bool:
	return tool == Tool.DRAW and plane != null and not _measures_line()


func _measures_line() -> bool:
	## Digits for a first point on a line are the distance from its nearer end, with a plane on too.
	if tool != Tool.DRAW or _latched == null or _from != null or plane == null or not has_digits():
		return false
	var mode := _plain_mode()
	mode.length = G.SAME_PLACE * 2 # any length will do that no line is shorter than
	var next := Rules.propose(state, _latched, null, mode, part, _through())
	return next is Rules.Proposal and not is_nan(next.from_end)


func across_up() -> bool:
	## Whether the two boxes are across and up. A first point has no line to measure a length or an angle on.
	return has_two_fields() and (_across_up or _from == null)


func _number(i: int) -> float:
	return NAN if _digits[i] == "" else (_digits[i] as String).to_float()


func _plain_mode() -> Rules.Mode:
	var m := Rules.Mode.new()
	m.plane = plane
	m.lock = lock
	m.snap = snap
	m.infer = infer
	m.other = _other
	return m


func mode() -> Rules.Mode:
	## The switches and what is typed.
	var m := _plain_mode()
	if not has_two_fields():
		m.length = _number(0)
	elif across_up():
		m.across = _number(0)
		m.up = _number(1)
	else:
		m.length = _number(0)
		m.angle = _number(1)
	return m


# Looking.

func aim_meant(aim: Aim) -> Aim:
	## While digits are typed the hand's own direction does not count, but the one that was meant when they were begun.
	return _latched if has_digits() and _latched != null else aim


func proposal(aim: Aim, still := false, walking := false) -> RefCounted:
	## What the trigger does next. Null when `aim` points nowhere, and when it is `still` on the end of the line just drawn. While digits are typed it goes the way
	## that was meant then.
	if still:
		return null
	var at := aim_meant(aim)
	match tool:
		Tool.DRAW:
			return Rules.propose(state, at, _from, mode(), part, _through(), walking)
		Tool.PULL:
			return Rules.propose_pull(state, at, base(), mode(), selected_lines().size(), part)
		Tool.MIRROR:
			return Rules.propose_mirror(state, at, selected_lines(), lock)
	return null


func preview_of(next: RefCounted) -> Preview:
	## What the trigger makes besides one line: the copies `next` leads to, or what the numbers say. Kept until something of it changes.
	if tool == Tool.DRAW:
		return Preview.new()
	var to: Variant = null
	if next is Rules.Proposal:
		to = next.end
	elif next is Rules.Mirror:
		to = [next.at, next.axis]
	elif next != null:
		to = next.words
	var key := [state, tool, selection.duplicate(), base(), to, _digits.duplicate(), copies, join, feet, _signs.duplicate(), start_id()]
	if _previewed.is_empty() or _previewed[0] != key:
		_previewed = [key, _preview(next)]
	return _previewed[1]


func _preview(next: RefCounted) -> Preview:
	match tool:
		Tool.PULL:
			if next is Rules.Proposal:
				return Preview.pulled(state, selected_lines(), G.sub(next.end, base()), copies, join)
		Tool.MIRROR:
			if next is Rules.Mirror:
				return Preview.mirrored(state, selected_lines(), next.axis, next.at)
		Tool.BOX:
			return Preview.boxed(state, _from.base, _box_reach(), feet)
		Tool.SPLIT:
			var bays := _bays()
			if bays > 0 and bays <= MOST_BAYS:
				var ends := _split_ends()
				return Preview.split_into(ends[0], ends[1], bays)
		Tool.BEND:
			var p := Preview.new()
			if not is_nan(_number(0)) and _why_not(next) == "":
				var arc: Array = Bends.round_corner(state, selection[0], _number(0)).get("arc", [])
				for i in range(1, arc.size()):
					p.lines.append([arc[i - 1], arc[i]])
			return p
	return Preview.new()


func _box_reach() -> PackedFloat64Array:
	## How far the frame goes along X, Y and Z. 0 for what is not typed yet.
	var typed := func(i: int) -> float: return 0.0 if is_nan(_number(i)) else _number(i)
	return G.v(typed.call(0) * _signs[0], typed.call(2) * _signs[1], typed.call(1) * _signs[2])


func _split_ends() -> Array:
	return state.ends_of(state.line(selected_lines()[0]))


func _bays() -> int:
	## Split: how many bays the numbers come to. -1 for none.
	var widest := _number(1)
	if not is_nan(widest):
		var ends := _split_ends()
		return -1 if widest <= G.SAME_PLACE else Preview.bays_for(G.dist(ends[0], ends[1]), widest)
	return -1 if is_nan(_number(0)) else int(_number(0))


func _why_not(next: RefCounted) -> String:
	## Why the tool can not do what `next` or the numbers say, or "".
	if next is Rules.Cannot:
		return next.words
	match tool:
		Tool.PULL, Tool.MIRROR:
			if next == null:
				return ""
			var made := preview_of(next).lines.size()
			if state.lines.size() + made > Preview.MOST_LINES:
				return "That is more than %d lines, the most a 3D sketch can have" % Preview.MOST_LINES
			return NOTHING_NEW if made == 0 else ""
		Tool.BOX:
			for i in 3:
				if _number(i) <= G.SAME_PLACE: # false for one that is not typed
					return "Type a %s more than 0" % BOX_NAMES[i].to_lower()
			return NOTHING_NEW if is_typed() and preview_of(next).is_empty() else ""
		Tool.SPLIT:
			if not has_digits():
				return ""
			var bays := _bays()
			if bays < 0:
				return "Type a width more than 0"
			if bays > MOST_BAYS:
				return "That is more than %d bays" % MOST_BAYS
			if bays > 1:
				return ""
			return "Type 2 bays or more" if _digits[1] == "" else "The whole line is no wider than that"
		Tool.BEND:
			var r := _number(0)
			var most := Bends.largest_bend(state, selection[0])
			if is_nan(most):
				return "No corner of two lines any more: the bend can only be taken off"
			if is_nan(r):
				return ""
			if r <= G.SAME_PLACE:
				return "Type a radius more than 0"
			return "" if r <= most * (1.0 + 1e-9) else "The lines are too short for that: %s mm at most" % G.plain_number(floorf(most * 10.0 + 1e-6) / 10.0)
	return ""


func is_typed() -> bool:
	## The numbers the tool wants are there, so the trigger makes something.
	return not _digits.has("") if tool == Tool.BOX else has_digits()


func _next_box() -> int:
	## Box frame: the first number that is missing, from the one being typed on. -1 when all are there.
	for i in 3:
		if _digits[(_field + i) % 3] == "":
			return (_field + i) % 3
	return -1


func _say_tool() -> String:
	## What a tool that wants numbers says.
	if not is_typed():
		match tool:
			Tool.BOX:
				return "Type the %s of the frame" % BOX_NAMES[_field].to_lower() if _digits[_field] == "" else "Next: the %s" % BOX_NAMES[_next_box()].to_lower()
			Tool.SPLIT:
				return "Type how many bays, or how wide they may be"
		return "Type the radius of the bend"
	match tool:
		Tool.BOX:
			return "box frame, %s" % " by ".join(range(3).map(func(i: int) -> String: return G.plain_number(_number(i), 2)))
		Tool.SPLIT:
			var ends := _split_ends()
			return "split into %d bays of %s mm" % [_bays(), G.plain_number(G.dist(ends[0], ends[1]) / _bays(), 2)]
	return "bend with a radius of %s mm" % G.plain_number(_number(0), 2)


func makes(next: RefCounted) -> String:
	## How many lines the trigger makes, for Pull, Mirror and Box frame.
	if note != "" or tool == Tool.DRAW or tool == Tool.BEND or _why_not(next) != "":
		return ""
	var n := preview_of(next).lines.size()
	if n == 0 or tool == Tool.BOX and not is_typed():
		return ""
	return "Will make %s" % ("1 line" if n == 1 else "%d lines" % n)


func say(next: RefCounted, aim: Aim) -> String:
	## The last `note`, or what the trigger does next.
	if note != "":
		return note
	var why := _why_not(next)
	if why != "":
		return why
	if tool >= Tool.BOX:
		return "%s: %s" % [CLICK, _say_tool()] if is_typed() else _say_tool()
	if next is Rules.Proposal and next.free and not selected_lines().is_empty():
		return "Pull or Mirror these, or %s to start here" % CLICK.to_lower()
	if next != null:
		return "%s: %s" % [CLICK, next.words]
	if tool == Tool.MIRROR:
		return "Move onto the point to mirror about"
	if tool == Tool.PULL:
		return "Point the way to pull"
	if _from == null:
		return "Move onto a point or a line to start" if selected_lines().is_empty() else "Pull or Mirror these, or move onto a point to draw more"
	if plane != null and aim.is_edge_on(plane.normal):
		return plane.edge_on_words()
	if has_digits():
		return "Now move in a direction"
	return "%s: finish here" % CLICK if _can_finish() else "Point in a direction, then type a length"


func keeps(next: RefCounted) -> String:
	## "Will keep: along X, the length".
	return next.keeps_words() if note == "" and is_drawing() and next is Rules.Proposal else ""


func _can_finish() -> bool:
	return not _run.is_empty() or not state.points.is_empty()


# The aim moved.

func moved(aim: Aim) -> void:
	## The user moved the hand: what was typed keeps its direction until it has moved far enough to mean another.
	note = ""
	if has_digits() and (_latched_from == null or G.dist(aim.seen_from(about()), _latched_from) > Aim.TURNS):
		_latched = aim
		_latched_from = null # it follows the hand from here on
	if _other:
		var next := proposal(aim)
		if not next is Rules.Proposal or next.off_point == null:
			_other = false


func view_changed(aim: Aim) -> void:
	## The part moved under the hand: nothing the user meant, so nothing typed changes direction.
	if has_digits() and _latched != null and _latched.gap(about()) >= Aim.STILL:
		_latched_from = aim.seen_from(about())


# Digits.

func key(k: String, aim: Aim, still := false) -> void:
	## 0 to 9, a point, or `<` to take the last one off.
	if tool == Tool.MIRROR:
		return
	note = ""
	if tool == Tool.PULL and field() == 1:
		_type_copies(k)
		return
	var had := has_digits()
	var box := field()
	var d: String = _digits[box]
	if k == "<":
		d = d.left(maxi(d.length() - 1, 0))
	elif k == ".":
		if d.contains(".") or d.length() >= 7 or tool == Tool.SPLIT and box == 0:
			return
		d = "0." if d == "" else d + "."
	elif k.length() == 1 and "0123456789".contains(k):
		if d.length() >= 7:
			return
		d += k
	else:
		return
	_digits[box] = d
	if tool == Tool.SPLIT and d != "":
		_digits[1 - box] = "" # bays, or how wide: not both
	if tool >= Tool.BOX:
		return
	if not has_digits():
		_unlatch()
	elif not had and not still:
		_latched = aim
		_latched_from = null if _from != null and aim.gap(about()) < Aim.STILL else aim.seen_from(about())


func _type_copies(k: String) -> void:
	if k == "<":
		_fresh_copies = copies < 10
		copies = 1 if _fresh_copies else copies / 10
	elif k.length() == 1 and "0123456789".contains(k):
		var n := k.to_int() if _fresh_copies else copies * 10 + k.to_int()
		if n > MOST_COPIES:
			note = "%d copies at most" % MOST_COPIES
		elif n > 0:
			copies = n
			_fresh_copies = false


func _unlatch() -> void:
	_latched = null
	_latched_from = null


func set_field(i: int) -> void:
	if i >= 0 and i < fields():
		_field = i
		_fresh_copies = true


func swap_fields() -> void:
	## Length and angle, or across and up.
	_across_up = not _across_up
	_clear()


func _clear() -> void:
	_other = false
	_digits = ["", "", ""]
	_field = 0
	_unlatch()


# Switches.

func toggle_snap() -> void:
	snap = not snap
	_other = false
	note = "Snap on" if snap else "Snap off. Lines still follow the axes or the plane"


func toggle_infer() -> void:
	infer = not infer
	note = "Infer on" if infer else "Infer off. Only what you type is kept"


func toggle_other() -> void:
	## Go to the point, or stay on the plane or the locked axis.
	_other = not _other
	note = ""


func other_words(next: RefCounted) -> String:
	## What `toggle_other` does now, for its button: "" when there is no such choice.
	if tool != Tool.DRAW or not next is Rules.Proposal or next.off_point == null:
		return ""
	if plane != null:
		return "Go to the point" if _other else "Stay on the plane"
	return "Stay on the axis" if _other else "Go to the point"


func set_lock(axis: int) -> void:
	## For one line. -1: whichever axis is nearest.
	note = ""
	if plane != null and tool == Tool.DRAW:
		return
	lock = axis
	_other = false


func set_plane(to: SketchPlane) -> void:
	## Null: along the axes.
	note = ""
	plane = to
	_first_plane = to
	lock = -1
	_clear()
	_on_picked = to != null and to.at != null and _from == null


func toggle_plane(aim: Aim) -> void:
	## On, starting with the one that faces the user most, and off.
	set_plane(facing(aim) if plane == null else null)


func next_plane(aim: Aim) -> void:
	## The plane that faces the user most, the other two, then the axes again.
	if plane == null or plane.at != null:
		set_plane(facing(aim))
		return
	var all := SketchPlane.main()
	var next: SketchPlane = all[(all.find(plane) + 1) % 3]
	var first := _first_plane
	set_plane(null if next == first else next)
	if plane != null:
		_first_plane = first


func tab(aim: Aim) -> void:
	## The app's Tab key: with digits typed it goes to the other box, else `next_plane`.
	if tool != Tool.DRAW:
		if fields() > 1:
			set_field((_field + 1) % fields())
	elif plane != null and has_digits():
		if has_two_fields():
			_field = 1 - _field
	else:
		next_plane(aim)


static func facing(aim: Aim) -> SketchPlane:
	var best: SketchPlane = null
	for p in SketchPlane.main():
		if best == null or absf(G.dot(p.normal, aim.direction)) > absf(G.dot(best.normal, aim.direction)) + 1e-9:
			best = p
	return best


# Doing.

func trigger(aim: Aim, still := false) -> Edit:
	## The trigger, or OK on the deck.
	note = ""
	var next := proposal(aim, still)
	var why := _why_not(next)
	if why != "":
		note = why
		return null
	match tool:
		Tool.BOX:
			var missing := _next_box()
			if missing < 0:
				return _make_box()
			set_field(missing)
			return null
		Tool.SPLIT, Tool.BEND:
			if not is_typed():
				note = _say_tool()
				return null
			if tool == Tool.BEND:
				return _set_bend(_number(0), "Bent")
			return _copy(Steps.split(selected_lines()[0], _bays()), "Split into %d bays" % _bays(), next)
		Tool.MIRROR:
			if next == null:
				note = "Move onto a point to mirror about"
				return null
			return _copy(Steps.mirror(selected_lines(), G.AXIS_KEYS[next.axis], next.point_id, next.line_id), "Mirrored", next)
		Tool.PULL:
			if next == null:
				note = Rules.MOVE_FIRST
				return null
			var distance := String.num(next.end[next.axis] - base()[next.axis], 6).to_float()
			return _copy(Steps.pull(selected_lines(), G.AXIS_KEYS[next.axis], distance, copies, join), "Pulled", next)
	if next != null:
		return _start(next) if _from == null else _line(next)
	if _from == null:
		note = "Nothing here yet. Move onto a point or a line to start from."
		return null
	if not has_digits() and _can_finish():
		return finish()
	note = Rules.MOVE_FIRST
	return null


func _start(at: Rules.Proposal) -> Edit:
	var before := snapshot()
	var steps := at.steps("", _new_id)
	var id: String = at.end_id if at.end_id != "" else steps[0]["id"]
	_add(steps)
	_before_run = [_last, _on_picked]
	_start_at(id)
	if at.end_id == "":
		_loose = [id]
	selection = []
	_clear()
	return null if steps.is_empty() else _edit(steps, before)


func _start_at(id: String) -> void:
	_from = Rules.From.point(id, state.place_of(id))
	_first_id = id
	_run = []
	_walked = []
	_loose = []
	_last = id
	_on_picked = false


func _line(to: Rules.Proposal) -> Edit:
	var before := snapshot()
	var steps := to.steps(_from.start_id, _new_id)
	var id: String = to.end_id if to.end_id != "" else steps[0]["id"]
	_add(steps)
	var drew := false
	for s in steps:
		if s["op"] == "add_line":
			_run.append(s["id"])
			drew = true
	if to.over_line != "" and to.end_id == "":
		_loose.append(id)
	_from = Rules.From.point(id, state.place_of(id))
	_walked = []
	_last = id
	lock = -1
	_clear()
	# Going back over lines that are there closes nothing.
	if drew and _run.size() > 1 and id == _first_id:
		steps = steps + _finish_run()
		note = "Closed. The lines you just drew are selected."
	return null if steps.is_empty() else _edit(steps, before)


func walk(aim: Aim, still := false) -> void:
	## Move without drawing. Nothing is sent: the line that follows keeps what was typed on the way.
	note = ""
	if not is_drawing():
		return
	var next := proposal(aim, still, true)
	if not next is Rules.Proposal:
		note = Rules.MOVE_FIRST if next == null else next.words
		return
	_walked.append([_from.base, next.end])
	var f := Rules.From.walk(_from.start_id, next.end, next.holds)
	f.caught = next.caught
	f.on_plane = next.on_plane
	_from = f
	lock = -1
	_clear()


func start_here() -> Edit:
	## Start a new run where the walk has come to.
	if not has_walked():
		return null
	note = ""
	var before := snapshot()
	var at := Rules.place_here(state, _from, infer)
	var steps := at.steps("", _new_id)
	var id: String = at.end_id if at.end_id != "" else steps[0]["id"]
	_add(steps)
	# The new point may be measured from the one the walk began at, which then has to stay.
	if at.end_id == "":
		_loose.append(id)
	var loose := _loose
	steps = steps + _finish_run(id)
	_before_run = [_last, _on_picked]
	_start_at(id)
	_loose = loose.filter(func(p: String) -> bool: return state.place_of(p) != null)
	selection = []
	return null if steps.is_empty() else _edit(steps, before)


func finish() -> Edit:
	## Done, or the trigger on the spot. The run stays selected for Pull or Mirror. Gives an edit only to take loose points away. With a tool on it only ends that.
	note = ""
	if tool != Tool.DRAW:
		cancel_tool()
		return null
	if _from == null:
		return null
	var before := snapshot()
	var steps := _finish_run()
	return null if steps.is_empty() else _edit(steps, before)


func _finish_run(keep := "") -> Array:
	## Ends the run and gives the step that takes away the points nothing came of, all but `keep`.
	var gone := _loose.filter(func(p: String) -> bool: return p != keep and state.place_of(p) != null and not state.uses_point(p))
	# One that a point which stays is measured from (it comes first in the relation) stays too.
	var again := not gone.is_empty()
	while again:
		again = false
		for one in state.relations + state.sizes:
			var p: Array = one["points"]
			if p.size() == 2 and gone.has(p[0]) and not gone.has(p[1]) and p[1] != State.ORIGIN:
				gone.erase(p[0])
				again = true
	if _from != null:
		_last = _from.start_id
	_from = null
	_walked = []
	if not _run.is_empty():
		selection = _run
	_run = []
	_first_id = ""
	_loose = []
	lock = -1
	_clear()
	if gone.is_empty():
		return []
	var steps := [Steps.delete(gone)]
	_add(steps)
	if gone.has(_last):
		_last = State.ORIGIN if state.place_of(_before_run[0]) == null else _before_run[0]
		_on_picked = _before_run[1]
	return steps


# The tools.

func can_start(which: Tool) -> bool:
	## Whether a tool fits what is selected or, for a box frame, whether a run has a start and no line yet.
	match which:
		Tool.PULL, Tool.MIRROR:
			return not selected_lines().is_empty()
		Tool.BOX:
			return _from != null and _run.is_empty() and not _from.walked
		Tool.SPLIT:
			return selection.size() == 1 and selected_lines().size() == 1
		Tool.BEND:
			# A bend whose corner has become straight can still be taken off.
			return selection.size() == 1 and (not Bends.corner_lines(state, selection[0]).is_empty() or not is_nan(Bends.bend_radius(state, selection[0])))
	return true


func start_numbers(which: Tool) -> void:
	## Box frame, Split or Bend. Nothing when it does not fit.
	if which < Tool.BOX or not can_start(which):
		return
	cancel_tool()
	note = ""
	tool = which
	_signs = [1, 1, -1]
	feet = true


func bend_there() -> float:
	## With the Bend tool: the radius of the bend at the selected point. NAN when it has none.
	return Bends.bend_radius(state, selection[0]) if tool == Tool.BEND else NAN


func unbend() -> Edit:
	## Takes the bend off.
	return null if is_nan(bend_there()) else _set_bend(null, "The corner is sharp again")


func _set_bend(radius: Variant, done: String) -> Edit:
	var before := snapshot()
	var steps := [Steps.set_bend(selection[0], radius)]
	cancel_tool()
	_add(steps)
	note = done
	return _edit(steps, before)


func _make_box() -> Edit:
	var before := snapshot()
	var at := _from.start_id
	var preview := preview_of(null)
	var steps := [Steps.box(at, _box_reach(), feet)]
	cancel_tool()
	steps.append_array(_finish_run(at)) # the start stays: the frame stands on it
	note = "Box frame made"
	selection = []
	var edit := _edit(steps, before)
	edit._picks = _picks
	edit.preview = preview
	return edit


func flip_box(axis: int) -> void:
	## Box frame: the other way along `axis`.
	note = ""
	_signs[axis] = -_signs[axis]


func toggle_feet() -> void:
	note = ""
	feet = not feet


func start_pull(aim: Aim) -> Edit:
	## Pull what is selected, from its point nearest the user. Like `finish` it may give an edit to send.
	if selected_lines().is_empty():
		return null
	var edit := _end_run()
	note = ""
	copies = 1
	_fresh_copies = true
	join = true
	lock = -1
	_clear()
	_pull_from = ""
	var near := INF
	for id in selected_lines():
		var l: Dictionary = state.line(id)
		for end in [l["a"], l["b"]]:
			var depth := G.dot(state.place_of(end), aim.direction)
			if _pull_from == "" or depth < near - 1e-9:
				near = depth
				_pull_from = end
	tool = Tool.DRAW if _pull_from == "" else Tool.PULL
	return edit


func start_mirror() -> Edit:
	## Mirror what is selected. Like `finish` it may give an edit to send.
	if selected_lines().is_empty():
		return null
	var edit := _end_run()
	_pull_from = ""
	tool = Tool.MIRROR
	note = ""
	lock = -1
	_clear()
	return edit


func _end_run() -> Edit:
	## Before Pull and Mirror. What is selected stays: it may be other lines than those of the run.
	if tool != Tool.DRAW:
		return null
	var chosen := selected_lines()
	var edit := finish()
	selection = chosen
	return edit


func cancel_tool() -> void:
	tool = Tool.DRAW
	_pull_from = ""
	lock = -1
	_clear()


func step_back() -> bool:
	## One step back in the tool that is on: what was typed last, the copies, the lock. False when there is nothing left to take back but the tool itself.
	note = ""
	if tool == Tool.PULL and field() == 1:
		_field = 0
		if copies != 1:
			copies = 1
			_fresh_copies = true
			return true
	for i in range(field(), -1, -1):
		if _digits[i] != "":
			_field = i
			_digits[i] = ""
			if not has_digits():
				_unlatch()
			return true
	if has_digits(): # (typed in a box further on)
		var kept := _field
		_clear()
		_field = kept
		return true
	if tool == Tool.PULL and copies != 1:
		copies = 1
		_fresh_copies = true
		return true
	if lock >= 0:
		lock = -1
		return true
	return false


func set_copies(n: int) -> void:
	copies = clampi(n, 1, MOST_COPIES)


func toggle_join() -> void:
	join = not join


func _copy(step: Dictionary, done: String, next: RefCounted) -> Edit:
	var before := snapshot()
	var preview := preview_of(next)
	# The plane stays where the user was drawing: it does not follow the copies to the back of the frame.
	cancel_tool()
	note = done
	var edit := _edit([step], before)
	edit._picks = _picks
	edit.preview = preview
	return edit


# The server.

func waiting() -> int:
	## Edits sent and not answered yet.
	return _waiting.size()


func making() -> Array:
	## What the server is making just now: the previews to go on showing.
	return _waiting.map(func(e: Edit) -> Preview: return e.preview).filter(func(p: Preview) -> bool: return not p.is_empty())


func is_waiting(edit: Edit) -> bool:
	return _waiting.has(edit)


func settled() -> State:
	## The sketch without what is waiting: what the server should have when everything before that is answered.
	return state if _waiting.is_empty() else _waiting[0].before.state


func is_guessed() -> bool:
	## Whether what is waiting may come back as something else than is shown here: the server clears up after a deletion, and pulls by itself.
	return _waiting.any(func(e: Edit) -> bool:
		return e.guessed or e.steps.any(func(s: Dictionary) -> bool: return s["op"] == "delete") or Steps.with_drawn(e.before.state, e.steps) == null)


func change(steps: Array, moved_to := {}) -> Edit:
	## Steps that no hand drew: a deletion, a size, a drag that left the points as in `moved_to`. They show at once where that needs no solving.
	var before := snapshot()
	note = ""
	var edit := _edit(steps, before)
	edit.chosen = true
	edit.moved = moved_to
	edit.guessed = steps.any(func(s: Dictionary) -> bool: return s["op"] != "set_line" and s["op"] != "set_bend")
	state = _shown(state, edit)
	_follow_points()
	return edit


func moved_on_since(then: Snapshot) -> bool:
	## Whether a start or a walk happened since `then`, with or without an edit.
	return _from != null and _from != then._from


func put_back(to: Snapshot) -> void:
	## Redo: the sketch and the run as in `to`. Only when nothing is `waiting`. Put `state` on the server too.
	_restore(to)


func put_run_back(to: Snapshot) -> void:
	## Undo of a start or a walk, for which nothing was sent: the run as in `to`, in the sketch as it is.
	var still_waiting := _waiting
	_restore(to.on(state))
	_waiting = still_waiting


static func _shown(before: State, edit: Edit) -> State:
	## `before` with `edit`, as far as that can be told here.
	var now := Steps.with_drawn(before, edit.steps)
	return (before if now == null else now).moved(edit.moved)


func _add(steps: Array) -> void:
	if not steps.is_empty():
		state = Steps.with_drawn(state, steps)


func _edit(steps: Array, before: Snapshot) -> Edit:
	var edit := Edit.new()
	edit.steps = steps
	edit.before = before
	_waiting.append(edit)
	return edit


func accepted(edit: Edit, now: State, made: Array = []) -> void:
	## The server did `edit`, and `now` is what it made of the sketch, `made` the ids of what it made for the steps. The answer to an edit that has been undone or
	## refused meanwhile changes nothing.
	var at := _waiting.find(edit)
	if at < 0:
		return
	_waiting = _waiting.slice(at + 1)
	_put_under(now)
	# Not when the user has gone on to something else meanwhile.
	if edit._picks == _picks and tool == Tool.DRAW:
		var points := made.filter(func(id: String) -> bool: return state.place_of(id) != null)
		if edit.steps[0]["op"] != "split":
			_keep_selected(selection + made.filter(func(id: String) -> bool: return state.line(id) != null))
		elif not points.is_empty():
			_keep_selected(points) # a split makes points only
	_follow()


func refused(edit: Edit, why: String) -> void:
	## The server refused `edit`: back to before it, and everything after it goes too. Do not send those. What was sent before it stays, as in `undo`.
	if _waiting.has(edit):
		undo(edit)
		note = why


func undo(edit: Edit) -> void:
	## Takes back `edit` and everything after it. Edits sent before it that are not answered yet stay: pass their answers to `accepted` as usual. When none is left
	## (`waiting` is 0), put `state` back on the server.
	var earlier := _waiting.slice(0, maxi(_waiting.find(edit), 0))
	_restore(edit.before)
	_waiting = earlier


func replaced(now: State) -> void:
	## The sketch changed some other way. What was drawn since and is not answered yet stays.
	_put_under(now)
	_follow()


func _put_under(now: State) -> void:
	## `now` is what the server has: the edits still waiting go on top of it.
	for later in _waiting:
		later.before = later.before.on(now)
		now = _shown(now, later)
	state = now


func _follow() -> void:
	## The points may have moved, or gone.
	_follow_points()
	if starts_at_origin and not _on_picked and _from == null and tool == Tool.DRAW and state.points.is_empty() and _waiting.is_empty():
		_start_at(State.ORIGIN)


func _follow_points() -> void:
	_keep_selected(selection.filter(state.has))
	_run = _run.filter(func(id: String) -> bool: return state.line(id) != null)
	if state.place_of(_last) == null:
		_last = State.ORIGIN
	_follow_run()
	# What the tool works on may be gone.
	if tool != Tool.DRAW and (not can_start(tool) or tool == Tool.PULL and base() == null):
		cancel_tool()


func _keep_selected(ids: Array) -> void:
	## What is selected became `ids` by itself: the user chose nothing else.
	var was := _picks
	selection = ids
	_picks = was


func _follow_run() -> void:
	if _from == null:
		return
	var at: Variant = state.place_of(_from.start_id)
	if at == null:
		_from = null
		_walked = []
		_loose = []
		_clear()
	elif not _from.walked or _from.holds.any(func(h: Variant) -> bool: return h != null and state.place_of(h["point"]) == null):
		_walked = []
		if _from.walked or not G.same(at, _from.base):
			_from = Rules.From.point(_from.start_id, at)
	else:
		_move_walk(at)


func _move_walk(start: PackedFloat64Array) -> void:
	## A walk goes with the points it is measured from.
	var to := _from.base
	for k in 3:
		var h: Variant = _from.holds[k]
		if h != null:
			to = G.with_axis(to, k, state.place_of(h["point"])[k] + h["offset"])
	if G.same(to, _from.base) and G.same(start, _walked[0][0]):
		return
	var by := G.sub(to, _from.base)
	_walked = _walked.map(func(w: Array) -> Array: return [G.add(w[0], by), G.add(w[1], by)])
	_walked[0][0] = start
	# What it came to may not have moved the same way.
	var f := Rules.From.walk(_from.start_id, to, _from.holds)
	f.on_plane = _from.on_plane
	_from = f


func snapshot() -> Snapshot:
	## The sketch and the run as they are, for `put_back` and `put_run_back`.
	var s := Snapshot.new()
	s.state = state
	s._from = _from
	s._walked = _walked.duplicate()
	s._run = _run.duplicate()
	s._first_id = _first_id
	s._loose = _loose.duplicate()
	s._selection = selection.duplicate()
	s._last = _last
	s._on_picked = _on_picked
	s._before_run = _before_run
	s._picks = _picks
	return s


func _restore(to: Snapshot) -> void:
	## The sketch and the run as they were.
	_waiting = []
	tool = Tool.DRAW
	_pull_from = ""
	state = to.state
	_from = to._from
	_walked = to._walked.duplicate()
	_run = to._run.duplicate()
	_first_id = to._first_id
	_loose = to._loose.duplicate()
	selection = to._selection
	_picks = to._picks
	_last = to._last
	_on_picked = to._on_picked
	_before_run = to._before_run
	lock = -1
	note = ""
	_clear()
	_follow_points() # the sketch in it may be newer than the run
