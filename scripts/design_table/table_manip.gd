extends RefCounted
## Handling the part that is on the design table, entirely on the TABLE'S COPY and independent of the arena: the
## real part's pose, the model's pose and the world's scale are never touched while the part is on the table.
##
##   * ONE hand gripping the part moves it (it follows the hand 1:1, through the same steadiness filter as an arena
##     part). Turning is two-handed so a wrist twitch never spins it, except behind a modifier: with the LEFT stick pressed
##     the part turns with the wrist (turn_held()), about the hand.
##   * TWO hands gripping it move it with the midpoint between them, turn it as the line between them swings and scale it
##     as they spread or close, all about the midpoint (table_pose.gd). The second grip may be anywhere over the table.
##   * The right STICK spins it about the slab's up axis and tips it; A pulls it nearer, B pushes it farther. These
##     belong to the table only while it is ENGAGED. They go by the part's middle, or, when that is not over the slab, by what is in view (table_sight.gd `focus`).
##   * WITH A SKETCH OPEN and "Orbit lock" the grips drive the sketch CANVAS instead (the part and its tilt stay put): one hand on the
##     sheet pans the canvas, two hands zoom it about the midpoint between them (table_editor.gd: canvas_set).
##   * LETTING GO over the slab leaves it on the table; letting go beyond it sends the real part back to the arena
##     where you let go (design_table.gd: send_to_arena). A part LARGER than the table, or one with a sketch open, only slides: it stays where it was let go
##     of, and comes back just far enough when nothing of it would be left in view.
##
## ENGAGED is automatic, no button: a hand is gripping the part, or the right laser is on the part or its sketch sheet
## (and not on the tool deck, which claims the stick for itself). The table shows it (the slab's frame glows, a
## "Table active" chip appears on the deck) and ticks the right hand as it comes and goes; a short grace period keeps
## it from flickering as the laser sweeps across the edge of the part. It is the same rule that makes the stick scroll
## a window when the laser is on it.
##
## Gripping the part sets a "table_part_held" meta on the hand (the convention "window_held" and "section_gizmo_held"
## already use), which two_hand_model.gd reads so the grip doesn't also drag the world.

signal engaged_changed(on: bool)

const TablePose := preload("res://scripts/design_table/table_pose.gd")
const TableSeat := preload("res://scripts/design_table/table_seat.gd")
const OneEuro := preload("res://scripts/one_euro.gd")
const TwoHandModel := preload("res://scripts/two_hand_model.gd")
const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")

const ENGAGE_GRACE := 0.15 ## seconds the laser may be off the part before the table lets go of the stick
const LASER_MARGIN := 1.4 ## the laser counts as "on the part" within this multiple of its bounding sphere (the sketch sheet is bigger than the part)
const MIN_HEIGHT := 0.05 ## metres: a part left on the table keeps its middle at least this far above the slab
const SAME_SPOT := 0.001 ## metres: the spot that is turned about has not been moved by something else as long as it is this near to where it was

var rotate_speed_degrees := 90.0
var nudge_rate := 0.6 ## A / B move the part this fraction of its distance from your hand every second
var nudge_min_speed := 0.05
var nudge_max_speed := 0.5
var nudge_min_distance := 0.15 ## A stops pulling the part this close to your hand
var stick_deadzone := 0.15
var engaged := false
var carry_outside := false ## a hand is carrying the part past the slab: letting go sends it to the arena

var _table ## design_table.gd
var _grips := {} ## hand -> {offset: Vector3 (part middle minus hand, console frame), filter: OneEuro}
var _prev := {} ## hand -> its filtered console-frame position last frame (two-hand grips)
var _lost_for := 0.0
var _turning := {} ## while the stick is over: {spot (of the part, mm), at (console frame)}. The spot stays the same for as long as the stick is held
var _pushing := {} ## the same while A or B is down
var _prev_basis := {} ## hand -> its orientation in the console frame last frame (one-hand turn)
var turn_modifier: Callable = Callable() ## (hand) -> bool: the one-hand turn modifier is held. Default: the LEFT stick pressed (the right stick click is the world-scale pad)


func setup(table) -> void:
	_table = table


func is_gripping() -> bool:
	return not _grips.is_empty()


func grip_count() -> int:
	return _grips.size()


func owns_stick(hand: Object) -> bool:
	## True for the right hand while the table is engaged: the controller and locomotion leave its stick and A/B to us.
	return engaged and hand == _table._right


# --- Gripping ---------------------------------------------------------------------------

func try_grab(hand: XRController3D) -> bool:
	## controller.gd asks on every grip. True if this grip is now on the part on the table.
	if not _table.is_open() or _table.seated == null or _table.pivot == null or _grips.has(hand) or _grips.size() >= 2:
		return false
	var touching: bool = _table.sight.reaches(hand.global_position, _table.lift_reach) if _table.sight.large \
			else hand.global_position.distance_to(_table.pivot.global_position) <= _table.part_radius() + _table.lift_reach
	if not touching and _table.editor != null and _table.editor.sheet_reaches(hand.global_position):
		touching = true # with a sketch open the whole sheet is the thing to grab, not only the part's own bounding sphere
	if not touching:
		# A second hand may join from anywhere over the table, so you don't have to find the part with both.
		if _grips.is_empty() or not TableSeat.in_drop_zone(_table.to_local(hand.global_position), _table.slab_size, _table.drop_floor, _table.drop_ceiling):
			return false
	_table.stop_pose_tween()
	var filter := OneEuro.new()
	var level := clampi(int(hand.get("steadiness") if hand.get("steadiness") != null else 2), 0, TwoHandModel.STEADINESS_NAMES.size() - 1)
	filter.min_cutoff = maxf(TwoHandModel.STEADINESS_CUTOFF_HZ[level], 0.01)
	filter.beta = TwoHandModel.STEADINESS_BETA
	filter.reset(hand.global_position)
	_grips[hand] = {"offset": Vector3.ZERO, "filter": filter, "steady": level > 0}
	hand.set_meta("table_part_held", true)
	_rebase()
	UiFeedback.haptic(hand, "grab")
	_set_engaged(true)
	_lost_for = 0.0
	return true


func release(hand: Object) -> bool:
	## controller.gd calls this when a grip lets go. True if this hand was holding the part. When the LAST hand lets go,
	## the part either stays on the table or goes back to the arena, depending on where it is.
	if not _grips.has(hand):
		return false
	_grips.erase(hand)
	_prev.erase(hand)
	_prev_basis.erase(hand)
	if is_instance_valid(hand):
		hand.set_meta("table_part_held", false)
	if _grips.is_empty():
		_finish()
	else:
		_rebase() # one hand left: carry on moving it from where it is, no jump
	return true


func cancel() -> void:
	## The part left the table (closed, returned, or the model was replaced): drop every grip without deciding anything.
	for hand in _grips.keys():
		if is_instance_valid(hand):
			hand.set_meta("table_part_held", false)
	_grips.clear()
	_prev.clear()
	_prev_basis.clear()
	_turning = {}
	_pushing = {}
	_set_carry_outside(false)
	_set_engaged(false)
	_lost_for = 0.0


func _rebase() -> void:
	## Re-measures the grips from the part's pose right now, so going between one and two hands never jumps.
	for hand in _grips:
		var local: Vector3 = _table.to_local(hand.global_position)
		_grips[hand]["offset"] = _table.pivot.position - local
		(_grips[hand]["filter"] as OneEuro).reset(hand.global_position)
		_prev[hand] = local
		_prev_basis[hand] = (_table.global_transform.basis.inverse() * (hand as Node3D).global_transform.basis).orthonormalized()


func pose_changed() -> void:
	## The part was put elsewhere under the hands that hold it (it was made again, larger): they go on from there.
	_rebase()
	_turning.erase("at")


func _finish() -> void:
	_set_carry_outside(false)
	if _table.seated == null or _table.pivot == null:
		return
	var centre: Vector3 = _table.pivot.position
	if _table.sketch_open() or _table.sight.large:
		# It stays where it was let go of. (Sending the part away would end a sketch, and with a part larger than the table there is no telling when it is "off" it.)
		_table.sight.bring_back()
		UiFeedback.haptic(_table._right, "confirm")
	elif TableSeat.in_drop_zone(centre, _table.slab_size, _table.drop_floor, _table.drop_ceiling):
		centre.y = maxf(centre.y, MIN_HEIGHT)
		_table.pivot.position = centre
		UiFeedback.haptic(_table._right, "confirm")
	elif _table.sight.astray:
		_table.sight.bring_back()
	else:
		_table.send_to_arena(_table.pivot.global_position)


# --- Per frame ------------------------------------------------------------------------------

func process(delta: float) -> void:
	if _table.seated == null or _table.pivot == null or not _table.is_open():
		if not _grips.is_empty() or engaged:
			cancel()
		return
	for hand in _grips.keys():
		if not is_instance_valid(hand):
			_grips.erase(hand)
			_prev.erase(hand)
	if _grips.is_empty() and _prev.size() > 0:
		_prev.clear()
	match _grips.size():
		1:
			_follow_one(delta)
		2:
			_follow_two(delta)
	if not _grips.is_empty():
		_turning.erase("at") # (the hands moved it: the spot is turned about where it is now)
	_set_carry_outside(not _grips.is_empty() and not _table.sketch_open() and not _table.sight.large and not _table.sight.astray and not TableSeat.in_drop_zone(_table.pivot.position, _table.slab_size, _table.drop_floor, _table.drop_ceiling))
	_update_engaged(delta)
	if engaged:
		var right: XRController3D = _table._right
		drive_input(right.get_vector2("primary"), right.is_button_pressed("ax_button"), right.is_button_pressed("by_button"), delta)
	else:
		_turning = {}
		_pushing = {}


func _steady(hand: Object, delta: float) -> Vector3:
	var g: Dictionary = _grips[hand]
	var raw: Vector3 = hand.global_position
	return (g["filter"] as OneEuro).filter(raw, delta) if bool(g["steady"]) else raw


func turn_held(hand: Object) -> bool:
	## True while the one-hand turn modifier is down on a hand that holds the part (never with a sketch locked to its tilt).
	if _table.sketch_locked():
		return false
	if turn_modifier.is_valid():
		return bool(turn_modifier.call(hand))
	return hand != _table._right and hand is XRController3D and (hand as XRController3D).is_button_pressed("primary_click")


func _follow_one(delta: float) -> void:
	var hand: Object = _grips.keys()[0]
	var local: Vector3 = _table.to_local(_steady(hand, delta))
	var now_basis: Basis = (_table.global_transform.basis.inverse() * (hand as Node3D).global_transform.basis).orthonormalized()
	if turn_held(hand) and _prev_basis.has(hand):
		# The wrist turns the part: the hand's own rotation since last frame is applied to the part about the hand, as if it were held
		# in the fist (so the part's offset from the hand turns with it).
		var turn: Basis = (now_basis * (_prev_basis[hand] as Basis).inverse()).orthonormalized()
		_grips[hand]["offset"] = turn * (_grips[hand]["offset"] as Vector3)
		_table.apply_pose(_table.pivot.position, (turn * _table.pivot.basis.orthonormalized()).orthonormalized(), _table.user_scale)
	_prev_basis[hand] = now_basis
	_table.pivot.position = local + (_grips[hand]["offset"] as Vector3)
	_table.pin_sketch_plane()
	_prev[hand] = local


func _follow_two(delta: float) -> void:
	var keys := _grips.keys() # insertion order is stable, and only the line between the two hands matters
	var left: Object = keys[0]
	var right: Object = keys[1]
	var l: Vector3 = _table.to_local(_steady(left, delta))
	var r: Vector3 = _table.to_local(_steady(right, delta))
	var limits: Vector2 = _table.scale_limits()
	var step := TablePose.two_hand(_prev.get(left, l), _prev.get(right, r), l, r, _table.pivot.position, _table.pivot.basis.orthonormalized(), _table.user_scale, not _table.sketch_locked(), limits.y, limits.x)
	_table.apply_pose(step["centre"], step["rotation"], step["scale"])
	_table.pin_sketch_plane()
	_prev[left] = l
	_prev[right] = r


func drive_input(stick: Vector2, pull: bool, push: bool, delta: float) -> void:
	## The right stick and A / B while engaged. Split out so tests can drive it without an XR runtime.
	if _table.pivot == null or _table.seated == null:
		return
	var right: XRController3D = _table._right
	var editor = _table.get("editor")
	if editor != null and editor.dimension_stick(stick): # (before the ui_hover test: the sketch editor's own claim on the sheet sets it too)
		stick = Vector2.ZERO # F3: the stick steps the previewed dimension's kind, not the part
	if push and editor != null and editor.dimension_owns_b():
		push = false # F4: B steps back in the dimension flow (table_editor.gd), it does not push the part away
	if push and editor != null and editor.sketch3d.owns_b():
		push = false # and it ends the run, or goes a step back, in a 3D sketch
	if push and editor != null and editor.frame.owns_b():
		push = false # and from a joint or a member back to its frame
	if bool(right.get_meta("ui_hover", false)):
		return # the laser is on the tool deck: the stick is the deck's, not the part's
	if stick.length() >= stick_deadzone and not _table.sketch_locked(): # the sketch is tilted to face you: the stick must not spin or tip it away
		_table.stop_pose_tween()
		_turn_by_stick(stick, delta)
	else:
		_turning = {}
	var direction := 0.0
	if pull:
		direction -= 1.0
	if push:
		direction += 1.0
	if direction != 0.0:
		_table.stop_pose_tween()
		_push(direction, delta)
	else:
		_pushing = {}


func _spot_now(held: Dictionary) -> Dictionary:
	## Where the spot is that the stick or a button goes by: chosen when it starts, the same until it ends. While only the stick turns the part it
	## keeps the place it had to a hair, so that rounding does not walk a large part away; what moves the part on purpose moves or drops that place (`at`).
	if held.is_empty():
		held["spot"] = _table.sight.focus()
	var at: Vector3 = _table.pivot.transform * (_table.table_copy.transform * (held["spot"] as Vector3))
	if not held.has("at") or at.distance_to(held["at"]) > SAME_SPOT:
		held["at"] = at
	return held


func _turn_by_stick(stick: Vector2, delta: float) -> void:
	_turning = _spot_now(_turning)
	var rotation := TablePose.stick_turn(_table.pivot.basis.orthonormalized(), stick, delta, rotate_speed_degrees)
	var before: Vector3 = _table.pivot.position
	_table.apply_pose(TablePose.centre_about(_turning["at"], _table.table_copy.transform * (_turning["spot"] as Vector3), rotation, _table.user_scale), rotation, _table.user_scale)
	_shift_holds(_table.pivot.position - before)


func _push(direction: float, delta: float) -> void:
	_pushing.erase("at")
	_pushing = _spot_now(_pushing)
	var right: XRController3D = _table._right
	var from: Vector3 = _pushing["at"]
	var hand_local: Vector3 = _table.to_local(right.global_position)
	var aim: Vector3 = _table.global_transform.basis.inverse() * (-right.global_transform.basis.z)
	var speed := clampf(nudge_rate * hand_local.distance_to(from), nudge_min_speed, nudge_max_speed)
	var moved := TablePose.nudge(from, hand_local, aim, direction, speed, delta, nudge_min_distance)
	if _grips.is_empty():
		moved = TablePose.held_in_zone(moved, from, _table.slab_size, MIN_HEIGHT, _table.drop_ceiling) # a nudge never walks it off the table
	var before: Vector3 = _table.pivot.position
	_table.pivot.position += moved - from
	_table.pin_sketch_plane()
	if _turning.has("at"):
		_turning["at"] += _table.pivot.position - before
	_shift_holds(_table.pivot.position - before)


func _shift_holds(shift: Vector3) -> void:
	## A held part keeps the hold you have on it.
	for hand in _grips:
		_grips[hand]["offset"] = (_grips[hand]["offset"] as Vector3) + shift


# --- Engagement ---------------------------------------------------------------------------

func _update_engaged(delta: float) -> void:
	var want := not _grips.is_empty()
	if not want:
		want = laser_on_part()
	if want:
		_lost_for = 0.0
		_set_engaged(true)
	elif engaged:
		_lost_for += delta
		if _lost_for >= ENGAGE_GRACE:
			_set_engaged(false)


func laser_on_part() -> bool:
	## The right laser is on the part or its sketch sheet, and not on the tool deck or a window.
	var right: XRController3D = _table._right
	if right == null or bool(right.get_meta("ui_hover", false)):
		return false
	if _table.editor != null and _table.editor.hovering and not _table.editor.frame.points_in_world(): # (the frame in the world is not the part on the table, which may be before it)
		return true
	if _table.sight.large:
		return _table.sight.meets(right.global_position, -right.global_transform.basis.z)
	return TablePose.ray_near_sphere(right.global_position, -right.global_transform.basis.z, _table.pivot.global_position, _table.part_radius() * LASER_MARGIN)


func _set_engaged(on: bool) -> void:
	if engaged == on:
		return
	engaged = on
	if on and _grips.is_empty():
		UiFeedback.haptic(_table._right, "press") # entered by laser: a tick (entered by grip, the grab tick already says it)
	elif not on:
		UiFeedback.haptic(_table._right, "close")
	engaged_changed.emit(on)


func _set_carry_outside(on: bool) -> void:
	if carry_outside == on:
		return
	carry_outside = on
	_table.set_leave_cue(on)
	if on:
		UiFeedback.haptic(_table._right, "hover")
