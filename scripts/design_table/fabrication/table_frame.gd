extends RefCounted
## A frame (fabrication) on the design table, from the Fabrication tile to Done: what the hand, the panel and the deck do to the run (frame_run.gd), and when what is
## drawn is drawn again. The table's editor (table_editor.gd) owns one of these for as long as the table lives, as it does the 3D sketch's table_sketch.gd.
##
##   start(), reopen(id)          the tile, and Edit in the BUILD tree
##   hover(), press(), back()     each frame while it is open, the trigger, and B
##   exit(), cancel(), leave()    Done, Cancel, and the part (or the table) going away
##   options(), on_option()       the Properties panel
##   left_out()                   the features the table's copy is drawn without: the frame itself, whose members members_view.gd draws, and what comes after it

const Run := preload("res://scripts/design_table/fabrication/frame_run.gd")
const FrameApi := preload("res://scripts/design_table/fabrication/frame_api.gd")
const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameLines := preload("res://scripts/design_table/fabrication/frame_lines.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")
const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const Store := preload("res://scripts/design_table/fabrication/section_store.gd")
const MembersView := preload("res://scripts/design_table/fabrication/members_view.gd")
const Dots := preload("res://scripts/design_table/fabrication/dots.gd")
const FrameInWorld := preload("res://scripts/design_table/fabrication/frame_in_world.gd")
const CornerModels := preload("res://scripts/design_table/fabrication/corner_models.gd")
const JointCard := preload("res://scripts/design_table/fabrication/joint_card.gd")
const MemberCard := preload("res://scripts/design_table/fabrication/member_card.gd")
const SectionWindow := preload("res://scripts/design_table/fabrication/section_window.gd")
const CutListWindow := preload("res://scripts/design_table/fabrication/cut_list_window.gd")
const Look := preload("res://scripts/design_table/fabrication/look.gd")
const SketchPicks := preload("res://scripts/design_table/sketch_picks.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")
const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const TOOL := "fabrication"
const NEEDS := ["fabrications", "sections", "mesh.changed"] ## what the server must list
const NO_SERVER := "This server does not make frames. Update it to use Fabrication."
const ARM_MS := 4000 ## how long Cancel stays armed

var editor: Node
var table: Node3D
var api: FrameApi = null
var run: Run = null ## null while none is open
var catalogue: Sections = null
var store: Store = null
var view: MembersView = null
var dots: Dots = null
var world: FrameInWorld = null ## the same at true size, where the part is in the world
var models: CornerModels = null
var joint: JointCard = null
var member: MemberCard = null
var section_window: SectionWindow = null
var cut_list: CutListWindow = null
var busy := false ## Done or Cancel is waiting for the server

var pointed := {} ## what the laser is on: {"option": i}, {"joint": ends}, {"line": a line that can be a member}, {"member": id}, {"no": why it can not be one}; with "world" when it is on it there
var _seat: Node3D = null
var _edit_id := "" ## the frame the tile was pressed for by Edit
var _opening := 0 ## counts, so that a late answer to an earlier request opens nothing
var _layout: FrameLayout = null
var _lines := FrameLines.new()
var _lines_key := []
var _armed_until := 0
var _said := ""
var _option_words := []
var _row_at: Variant = null ## where in the world the small models stand, for a joint that was opened there
var _taken_at := 0 ## when the server last took a change (ms); 0: none since the frame was opened
var _untold_since := 0 ## the first of the changes that the guests of a live session were not told of; 0: none
var _for_members: Array = [] ## the members that the section window was opened for; empty: it is for the lines that are taken next


func setup(of_editor: Node, of_table: Node3D) -> void:
	editor = of_editor
	table = of_table


func is_open() -> bool:
	return run != null


func editing() -> bool:
	## A frame that was there before is open: the copy is drawn without it.
	return run != null and run.before != null


func left_out() -> Array:
	if run == null or run.feature_id == "":
		return []
	var rows: Array = table.build.features.map(func(f: Dictionary) -> String: return str(f["id"]))
	var at := rows.find(run.feature_id)
	return [run.feature_id] if at < 0 else rows.slice(at)


# In.

func reopen(feature_id: String) -> void:
	## From its row in the BUILD tree.
	if not _may_open("Edit"):
		return
	if table.active_tool != "":
		table.manager.deactivate()
	_edit_id = feature_id
	table.manager.activate(TOOL) # (start, below, by way of the tool)


func _may_open(button: String) -> bool:
	if table.table_copy == null or editor.part_id == "":
		table.set_status("Put a part on the table first: carry one over it and let go, or pick one in the tree.")
	elif editor.session != null or editor.sketch3d.is_open():
		table.set_status("A sketch is open. Press Exit sketch first, then %s." % button)
	elif is_open():
		table.set_status("A frame is open. Press Done first, then %s." % button)
	elif table.build.is_rolled_back_any():
		table.set_status("The part is rolled back. Roll forward in the Build tree before adding to it.")
	else:
		return editor.state != "opening"
	UiFeedback.haptic(table._right, "error")
	return false


func start() -> bool:
	## The tile was pressed: a new frame, or the one Edit named.
	var edit_id := _edit_id
	_edit_id = ""
	if not _may_open("Fabrication"):
		_tile_off()
		return false
	_opening += 1
	var mine := _opening
	var part_id: String = editor.part_id
	editor.set_state("opening")
	table.set_status("Opening the frame..." if edit_id != "" else "Getting the sections...")
	await editor.load_server_features()
	var words := "" if NEEDS.all(editor.server_has) else NO_SERVER
	var with := {}
	if words == "" and mine == _opening:
		if api == null or api.cad != editor.api:
			api = FrameApi.new(editor.api)
		var got := await api.sections()
		words = got["words"]
		if got["ok"]:
			catalogue = got["value"]
		if words == "" and edit_id != "" and mine == _opening:
			got = await api.read(part_id, edit_id)
			words = got["words"]
			with = got["value"] if got["ok"] else {}
	if mine != _opening or table.table_copy == null or editor.part_id != part_id:
		return false
	if words != "":
		editor.set_state("pick_plane")
		table.set_status(words if words == NO_SERVER else "Couldn't open the frame: %s" % words)
		UiFeedback.haptic(table._right, "error")
		_tile_off()
		return false
	_enter(with)
	return true


func forget_start() -> void:
	## Another tool was chosen while it was opening.
	_opening += 1
	_edit_id = ""
	if editor.state == "opening" and run == null:
		editor.set_state("pick_plane")


func _tile_off() -> void:
	if table.active_tool == TOOL:
		table.manager.deactivate.call_deferred()


func _enter(edit: Dictionary) -> void:
	if store == null:
		store = Store.read()
	var its := {}
	if not edit.is_empty():
		var state := FrameState.new(edit["state"])
		var sources := state.sources()
		if not sources.is_empty():
			its = FrameState.choice_of_section(state.section_by_key(sources[-1]["section"]))
	if its.is_empty() and not store.recent.is_empty():
		its = store.recent[0]
	run = Run.new(api, editor.part_id, its, edit)
	var at: int = -1 if edit.is_empty() else table.build.index_of(run.feature_id)
	if at >= 0:
		run.after = table.build.features.slice(at + 1).map(func(f: Dictionary) -> String: return str(f.get("id", "")))
	busy = false
	pointed = {}
	_layout = null
	_lines_key = []
	_armed_until = 0
	_said = ""
	_row_at = null
	_taken_at = 0
	_untold_since = 0
	_seat = table.seated
	view = MembersView.new()
	table.table_copy.add_child(view)
	view.failed.connect(func(words: String) -> void: table.set_status("The members could not be drawn: %s" % words))
	dots = Dots.new()
	table.table_copy.add_child(dots)
	world = FrameInWorld.new()
	table.add_child(world)
	world.setup(table, view)
	world.shown = store.in_world and table._seat_shown # (a part that the user hid there stays so)
	models = CornerModels.new()
	table.add_child(models)
	run.changed.connect(_on_changed)
	run.taken.connect(_on_taken)
	editor.set_state(TOOL)
	editor.clear_part_selection() # (its drawer would stand before the frame)
	if editor.markers != null:
		editor.markers.set_markers_visible(false)
	if edit.is_empty():
		table.set_status("Pull on lines to make members of them." if not its.is_empty() else "Choose a section, then pull on lines to make members of them.")
		if its.is_empty():
			ask_section()
	else:
		table.build.edit_begun(run.feature_id)
		table.set_status("Editing the frame. Pull on a line to take it in, on a member or a joint to change it, then Done.")
		editor.refresh_view()
		editor.sync_rest_sketches()
		_draw_members()
	_on_changed()


# Out.

func exit() -> bool:
	## Done. False when the server does not have the frame as it is: it stays open, and the words say why.
	if run == null or busy:
		return false
	var r := run
	var seat: Variant = _seat
	_set_busy("Finishing the frame...")
	var saved := await r.finish()
	if r != run:
		_went_meanwhile(r, seat, saved)
		return false
	busy = false
	if not saved:
		_stay_open("The frame is not finished")
		return false
	var changed := r.is_changed()
	var gone := r.feature_id == ""
	if r.before != null and not r.went.is_empty():
		_forget(r)
	var made := r.before == null and not gone
	if made:
		editor.feature_stack.append(r.feature_id)
		editor.created_requests[r.feature_id] = {"type": TOOL, "route": FrameApi.ROUTE, "body": {"state": r.state.json}}
	elif changed and not gone and not r.state.same(r.before):
		editor.feature_stack.append({"kind": "edit", "id": r.feature_id, "type": TOOL, "payload": {"state": r.before.json}, "redo_payload": {"state": r.state.json}})
	if made or changed:
		editor.redo_stack.clear() # a new action: what was taken back can't be put back any more
	_close()
	if made or r.before != null and changed:
		await _rebuilt("Frame kept." if made else ("Every line was taken out, so the frame is gone." if gone else ("Frame changed. It had been deleted somewhere else, so it was made again." if r.still_here != null else "Frame changed.")))
	else:
		_show_as_it_was(r)
		table.set_status("No line was taken, so there is no frame." if r.before == null else "Frame closed. Nothing was changed.")
	return true


func cancel() -> bool:
	## Puts the frame back as it was opened, or takes a new one away. What was changed is lost, so a second press is asked for.
	if run == null or busy:
		return false
	var r := run
	if r.is_changed() and Time.get_ticks_msec() > _armed_until:
		_armed_until = Time.get_ticks_msec() + ARM_MS
		table.set_status("Press Cancel again to lose what you changed since this frame was opened.")
		UiFeedback.haptic(table._right, "press")
		return false
	_armed_until = 0
	var seat: Variant = _seat
	_set_busy("Putting the frame back...")
	var put_back := await r.cancel()
	if r != run:
		_went_meanwhile(r, seat, put_back)
		return false
	busy = false
	if not put_back:
		_stay_open("The frame could not be put back")
		return false
	_close()
	if r.before != null and not r.went.is_empty(): # (it was taken away in between, and is made again)
		_forget(r)
		editor.redo_stack.clear()
		if r.feature_id == "":
			await _rebuilt("The frame was deleted somewhere else, and is gone.")
			return true
		await _rebuilt("The frame is as it was. What was built on it is gone." if r.went.any(func(id: String) -> bool: return not id in r.own_ids) else "The frame is as it was.")
		return true
	_show_as_it_was(r)
	UiFeedback.haptic(table._right, "close")
	table.set_status("The new frame is taken away." if r.before == null else "The frame is as it was.")
	return true


func _forget(r: Run) -> void:
	## Undo leaves out what went with the frame. When somebody else deleted it, that is all that the part did not have any more.
	var gone := r.went.duplicate()
	if r.still_here != null:
		for entry in editor.feature_stack:
			var id := str(entry["id"]) if entry is Dictionary else str(entry)
			if not r.still_here.has(id) and not gone.has(id):
				gone.append(id)
	editor.forget_features(gone)


func _show_as_it_was(r: Run) -> void:
	if _taken_at > 0:
		_tell_guests(r.part_id, table.seated) # (they may have seen it as it was in between)
	if r.before != null:
		editor.refresh_view()
	table.build.reload()
	if cut_list != null and cut_list.is_open():
		cut_list.refresh()


func _rebuilt(said: String) -> void:
	table.set_status("Rebuilding the part...")
	UiFeedback.haptic(table._right, "confirm")
	var on_table: Node3D = table.seated
	var rebuilt: bool = await editor.refresh_geometry()
	if not is_instance_valid(table):
		return
	if not is_instance_valid(on_table) or table.seated != on_table: # it left meanwhile, and what was said of that stands
		table._main.mark_dirty()
		return
	if rebuilt:
		table.notify_edited(editor.part_id, editor._edited_nodes)
		editor.sync_undo_redo()
		table.set_status(said)
	else:
		_tell_guests(editor.part_id, on_table)
		table.build.reload()
		table.set_status("%s The part's shape couldn't be fetched again." % said)


func _set_busy(said: String) -> void:
	busy = true
	table.set_status(said)
	editor._update_options()


func _stay_open(what: String) -> void:
	table.set_status("%s: %s." % [what, run.error.trim_suffix(".") if run.error != "" else "the server does not have it all"])
	UiFeedback.haptic(table._right, "error")
	_tile_on()
	editor._update_options()


func _close() -> void:
	## The part stays on the table.
	run.end()
	_detach()
	editor.set_state("pick_plane")
	table.build.edit_ended()
	if editor.markers != null and is_instance_valid(editor.markers):
		editor.markers.set_markers_visible(true)
		editor.sync_plane_markers()
	if table.active_tool == TOOL:
		table.manager.deactivate()
	editor.sync_rest_sketches()
	editor.sync_undo_redo()


func _detach() -> void:
	run = null
	joint = null
	member = null
	_layout = null
	pointed = {}
	for n in [view, dots, world, models]:
		if is_instance_valid(n):
			n.queue_free()
	view = null
	dots = null
	world = null
	models = null
	table.world_preview.covered = false
	if section_window != null:
		section_window.close()


func leave() -> void:
	## The part goes from the table, or the table closes. What was made is kept, as with a sketch.
	_opening += 1
	_edit_id = ""
	if cut_list != null and cut_list.is_open():
		cut_list.close()
	if run == null:
		return
	var r := run
	var waits := busy
	var seat: Variant = _seat
	_detach()
	busy = false
	if table.active_tool == TOOL:
		table.manager.deactivate.call_deferred()
	if not waits: # (else Done or Cancel is at it already, and goes on)
		_went_meanwhile(r, seat, await r.finish())


func _went_meanwhile(r: Run, seat: Variant, done: bool) -> void:
	r.end()
	if not is_instance_valid(table):
		return
	if _taken_at > 0:
		_tell_guests(r.part_id, seat)
	if r.is_changed() or not done:
		table._main.mark_dirty()
		editor.show_part_in_world(r.part_id, seat, not done) # (the part went back to the world before this was done)
	if not done:
		table.set_status("The frame that was open could not be finished: %s." % r.error.trim_suffix("."))
		UiFeedback.haptic(table._right, "error")


func dropped(feature_ids: Array) -> void:
	## Features were deleted in the BUILD tree: with the open frame among them there is nothing left to finish.
	if run != null and run.feature_id != "" and feature_ids.has(run.feature_id):
		_close()


# The tile. It stays lit while the frame is open: pressed again it is Done, and another tool has to wait for that.

func tool_changed(tool_id: String) -> void:
	if tool_id == "":
		_tile_went_off.call_deferred()
	elif tool_id != TOOL:
		editor.sketch_3d_blocks("choose another tool")
		UiFeedback.haptic(table._right, "error")
		_tile_on.call_deferred()


func _tile_went_off() -> void:
	if run != null and table.active_tool == "" and not busy:
		await exit()


func _tile_on() -> void:
	if run != null and table.active_tool != TOOL:
		var said: String = table.status()
		table.manager.activate(TOOL)
		table.set_status(said) # (why, and not the tool's hint)


# What is drawn.

func _on_changed() -> void:
	if run == null:
		return
	_sync_cards()
	var said := run.error if run.error != "" else run.hint
	if said != _said:
		_said = said
		if said != "":
			table.set_status(said + ("" if said.ends_with(".") else "."))
			UiFeedback.haptic(table._right, "error")
	editor._update_options()
	editor.sync_undo_redo()


func _on_taken() -> void:
	_taken_at = Time.get_ticks_msec()
	if run == null: # the part has left the table, and this was still on its way
		return
	if _untold_since == 0:
		_untold_since = _taken_at
	_draw_members()
	if cut_list != null and cut_list.is_open():
		cut_list.refresh()


func _draw_members() -> void:
	if run.feature_id != "" and view != null:
		view.ask(api, run.part_id, run.feature_id, left_out().filter(func(id: String) -> bool: return id != run.feature_id), table._main.quality)


func _keep_guests_told() -> void:
	## Each frame: when the user rests, or after a while. Each time costs the server the whole part, and the user's own calls wait for that.
	var now := Time.get_ticks_msec()
	if _untold_since > 0 and not run.working() and (now - _taken_at >= Look.GUESTS_REST_MS or now - _untold_since >= Look.GUESTS_MOST_MS):
		_untold_since = 0
		_tell_guests(run.part_id, table.seated)


func _tell_guests(part_id: String, node: Variant) -> void:
	## Of a live session that is hosted here: they see the part as the server has it, the open frame with it.
	if table._main.session != null and table._main.session.is_presenter():
		table._main.tell_guests(await editor._copies_with(part_id, node))


func points_in_world() -> bool:
	return pointed.has("world")


func lines() -> FrameLines:
	## The lines in view that can be members, and their places.
	var flat: Variant = editor.rest_sketches if is_instance_valid(editor.rest_sketches) else null
	var in_3d: Variant = editor.rest_sketches_3d if is_instance_valid(editor.rest_sketches_3d) else null
	var key := [flat, 0 if flat == null else flat.built, in_3d, 0 if in_3d == null else in_3d.built]
	if key != _lines_key:
		_lines_key = key
		_lines = FrameLines.new(_curves())
		_layout = null
	return _lines


func _curves() -> Array:
	return (editor.rest_sketches.candidates() if is_instance_valid(editor.rest_sketches) else []) + (editor.rest_sketches_3d.lines if is_instance_valid(editor.rest_sketches_3d) else [])


func layout() -> FrameLayout:
	## The frame as it is built; null before anything is.
	if run == null or run.answer.is_empty():
		return null
	var with := lines()
	if _layout == null or not is_same(_layout.answer, run.answer):
		_layout = FrameLayout.new(run.answer, with)
	return _layout


func _sync_cards() -> void:
	var its := layout()
	var at := run.focused_joint()
	if its == null or at.is_empty():
		joint = null
		models.clear()
	else:
		if joint == null:
			joint = JointCard.new(run)
			joint.loaded.connect(_show_models)
		joint.show(its, at)
		models.set_chosen(joint.now())
	var ids: Array = run.focus.get("members", [])
	member = MemberCard.new(run, its, catalogue, ids) if its != null and not ids.is_empty() else null
	if view != null:
		view.light(member.body_ids() if member != null else (cut_list._bodies_of(cut_list.chosen) if cut_list != null and cut_list.is_open() else []))
	if section_window != null and section_window.is_open() and not section_window.placing and not _for_members.is_empty() and (member == null or member.ids != _for_members):
		section_window.close() # it was opened for members that are left now
	if section_window != null and section_window.is_open() and section_window.placing:
		if member == null:
			section_window.close()
		else:
			section_window.ask_place(api, member.section_of(member.ids[0])["section"], member.choice(), member.one_section())


func _show_models() -> void:
	if joint == null or models == null:
		return
	var its := joint
	models.show_options(its.options, its.options.map(its.words_of), its.colour_of, 40)
	models.set_chosen(its.now())
	editor._update_options()


func drawn_box() -> Variant:
	## Round the members, in the part's mm; null while there are none.
	return view.box if view != null and view.box.size != Vector3.ZERO else null


func drawn_count() -> int:
	## Another one each time the members are drawn.
	return view.built if view != null else -1


func drawn_edges() -> PackedVector3Array:
	return view.edge_pairs() if view != null else PackedVector3Array()


func summary() -> Array:
	## The Properties panel's list of what is in hand.
	var its := layout()
	if joint != null:
		return [joint.title() + ": " + joint.about()] + its.warnings_at(joint.joint["ends"])
	if member != null:
		return [member.title() + ": " + member.about()]
	var out := []
	if its != null and not its.answer["members"].is_empty():
		var n: int = its.answer["members"].size()
		var mass: Variant = its.mass(its.answer["members"])
		out.append("%d member%s, %s" % [n, "" if n == 1 else "s", "mass not known" if mass == null else "%.1f kg" % mass])
		out.append_array(its.notes())
	return out


# The hand.

func hover() -> void:
	## Each frame while a frame is open.
	if run == null or view == null:
		return
	var right: Node3D = table._right
	var origin := right.global_position
	var dir := -right.global_transform.basis.z.normalized()
	var its := layout()
	if joint == null:
		_row_at = null
	if _row_at != null and is_instance_valid(table.seated):
		models.stand(_row_at, table.seated.global_basis)
	else:
		models.follow(table.slab_size, table.pivot.basis * table.table_copy.basis)
	world.follow(table._main.view_modes.shows_faces())
	table.world_preview.covered = world.visible
	_keep_guests_told()
	view.set_faces(table._main.view_modes.shows_faces())
	pointed = {}
	var lit := {}
	if not right.get_meta("ui_hover", false):
		lit = _find(its, origin, dir)
		if lit.is_empty():
			lit = _find_in_world(its, origin, dir)
	else:
		models.hover(-1)
	if not pointed.is_empty() and not editor._claim(lit["distance"]):
		pointed = {}
	editor.hovering = not pointed.is_empty()
	editor.highlight.set_hover_entity(right, table.table_copy, lit.get("entity", {}) if editor.hovering else {})
	dots.show_joints(its, run.focus.get("joint", []), pointed.get("joint", []))
	if world.visible:
		world.dots.show_joints(its, run.focus.get("joint", []), pointed.get("joint", []))
		world.hover(its, pointed.get("member", "") if points_in_world() else "")


func stands_before(origin: Vector3, dir: Vector3, distance: float) -> bool:
	## Something of an open frame is nearer along the laser than `distance`.
	return run != null and view != null and float(_find(layout(), origin, dir).get("distance", INF)) < distance


func _find(its: FrameLayout, origin: Vector3, dir: Vector3) -> Dictionary:
	## Fills `pointed`; gives {distance, entity (what lights)}. The small models come first, then the joints, then what is nearest of the lines, the members and the
	## straight edges of the part.
	var plate := models.under(origin, dir)
	if not plate.is_empty():
		pointed = {"option": plate["index"]}
		return plate
	var dot := dots.under(table.table_copy, origin, dir) if its != null else {}
	if not dot.is_empty():
		pointed = {"joint": dot["joint"]["ends"]}
		return dot
	var copy: Node3D = table.table_copy
	var curve := SketchPicks.nearest_of(_curves(), copy, origin, dir, Look.LINE_REACH)
	var its_member := _member_under(its, origin, dir)
	if not its_member.is_empty() and (curve.is_empty() or float(its_member["gap"]) < float(curve["gap"])):
		curve = its_member
	var edge: Dictionary = editor._edge_under_laser(origin, dir)
	if not edge.is_empty() and (curve.is_empty() or editor._edge_beats(edge, curve["points"], float(curve["distance"]))):
		var kinds: Dictionary = copy.get_meta("topology", {}).get(edge["body_id"], {}).get("edge_kinds", {})
		pointed = {"line": FrameLines.of_edge(edge["body_id"], int(edge["index"]))} if kinds.get(int(edge["index"]), "line") == "line" else {"no": "That edge is curved: members are straight"}
		return {"distance": edge["distance"], "entity": edge}
	if curve.is_empty():
		return {}
	if curve.has("member"):
		pointed = {"member": curve["member"]}
	else:
		var line := FrameLines.of_curve(curve)
		pointed = {"line": line} if not line.is_empty() else {"no": FrameLines.why_not(curve)}
	return {"distance": curve["distance"], "entity": curve}


func _find_in_world(its: FrameLayout, origin: Vector3, dir: Vector3) -> Dictionary:
	## The same for the frame in the world, where the laser is on nothing of the table that can be taken: what is behind the part on it or under its slab is not meant.
	var found := world.under(its, origin, dir)
	if found.is_empty():
		return {}
	var on_copy: Dictionary = editor._copy_ray(origin, dir)
	if _meets_slab(origin, dir, found["distance"]) or float(on_copy.get("distance", INF)) < float(found["distance"]):
		return {}
	pointed = {"world": true}
	if found.has("joint"):
		pointed["joint"] = found["joint"]["ends"]
		pointed["at"] = found["joint"]["at"]
	else:
		pointed["member"] = found["member"]
	return found


func _meets_slab(origin: Vector3, dir: Vector3, within: float) -> bool:
	## Whether the laser goes through the table's slab before that. (Over the slab it may go on to what stands behind the table.)
	var at: Variant = Plane(table.global_basis.y.normalized(), table.global_position).intersects_segment(origin, origin + dir * within)
	if at == null:
		return false
	var on: Vector3 = table.to_local(at)
	return absf(on.x) <= table.slab_size.x * 0.5 and absf(on.z) <= table.slab_size.y * 0.5


func _member_under(its: FrameLayout, origin: Vector3, dir: Vector3) -> Dictionary:
	## The member whose section the laser goes through, by its line.
	if its == null:
		return {}
	var of_size := {}
	for m in its.answer["members"]:
		var half := FrameState.half_size(its.state.section_by_key(m["section"]).get("section", {}))
		for id in m["line_ids"]:
			var ends := its.segment_of(id)
			if not ends.is_empty():
				of_size.get_or_add(half, []).append({"kind": "curve", "key": "member:%s" % id, "member": id, "points": PackedVector3Array(ends)})
	var scale: float = table.effective_scale()
	var best := {}
	for half in of_size:
		var found := SketchPicks.nearest_of(of_size[half], table.table_copy, origin, dir, maxf(half * scale * table.global_transform.basis.get_scale().x, Look.LINE_REACH))
		if not found.is_empty() and (best.is_empty() or found["gap"] < best["gap"]):
			best = found
	return best


func press() -> void:
	if run == null or busy or run.closing or pointed.is_empty():
		return
	if pointed.has("option"):
		joint.take(pointed["option"])
	elif pointed.has("joint"):
		_row_at = null
		if points_in_world():
			var eye: Node3D = table._camera
			_row_at = FrameInWorld.row_before(eye.global_position, world.global_transform * FrameLayout.vec(pointed["at"]), -eye.global_basis.z)
		run.set_focus({"joint": pointed["joint"]})
		table.set_status("Pull on one of the small models to make the corner that way. B goes back to the frame.")
	elif pointed.has("no"):
		run.say(pointed["no"])
	elif pointed.has("member"):
		_focus_member(pointed["member"])
	elif run.picking_sketch:
		if pointed["line"].has("sketch"):
			_take_sketch(pointed["line"]["sketch"], pointed["line"]["sketch_id"])
		else:
			run.say("That is an edge: pull on a line of a sketch")
	elif run.state.takes(pointed["line"]):
		_focus_member(run.state.member_of_line(pointed["line"]))
	elif run.section.is_empty():
		ask_section()
		table.set_status("Choose a section first, then pull on the line again.")
	else:
		run.set_focus({})
		run.change(run.state.with_lines([pointed["line"]], run.section, run.new_id))


func _focus_member(id: String) -> void:
	var its := layout()
	if its == null or not its.has_member(id):
		return # (its answer is still on its way)
	run.set_focus({"members": its.line_ids_of(id)})
	table.set_status("Change this member below, or go on to another. B goes back to the frame.")
	if cut_list != null and cut_list.is_open():
		cut_list.choose_body(its.pieces_of(id)[0]["body_id"])


func back() -> bool:
	## B: from a joint or a member to the frame. False when there is nothing to go back from.
	if not owns_b():
		return false
	if section_window != null and section_window.is_open():
		section_window.close()
	elif run.picking_sketch:
		run.set_picking_sketch(false)
	else:
		run.set_focus({})
	UiFeedback.haptic(table._right, "tick")
	return true


func owns_b() -> bool:
	return run != null and not busy and (not run.focus.is_empty() or run.picking_sketch or section_window != null and section_window.is_open())


# Whole sketches.

func _take_sketch(sketch: String, sketch_id: String) -> void:
	run.set_picking_sketch(false)
	if run.section.is_empty():
		ask_section()
	elif not run.change(run.state.with_whole_sketch(sketch, sketch_id, run.section, run.new_id)):
		run.say("The whole sketch is in the frame already")


func _one_sketch() -> Array:
	## The only sketch in view, or [].
	var all := lines().sketches()
	return all[0] if all.size() == 1 else []


func _whole_sketch_pressed() -> void:
	var one := _one_sketch()
	if one.is_empty():
		run.set_picking_sketch(not run.picking_sketch)
		if run.picking_sketch:
			table.set_status("Pull on a line of a sketch to take all its lines.")
	elif run.state.whole_source_of(one[0]).is_empty():
		_take_sketch(one[0], one[1])
	else:
		run.change(run.state.without_sketch(one[0], one[1], lines().of_sketch(one[0]).map(func(l: Dictionary) -> String: return l["member"])))


func _take_out(ids: Array) -> void:
	## Members, by their lines.
	var next := run.state
	for id in ids:
		var line := lines().of_member(id)
		if not line.is_empty():
			next = next.without_line(line)
		else:
			for s in next.sources():
				if FrameState.source_line_key(s).begins_with("edge:") and FrameState.member_id(str(s["id"])) == id:
					next = next.without_source(str(s["id"]), [id])
	run.set_focus({})
	if not run.change(next):
		run.say("Its sketch is hidden: show it to take the member out")


# The windows.

func ask_section() -> void:
	## The section of the lines that are taken next, or of the members in focus.
	_make_section_window()
	_for_members = member.ids.duplicate() if member != null else []
	var used := run.state.sections().map(func(s: Dictionary) -> Dictionary: return FrameState.choice_of_section(s))
	section_window.ask(api, catalogue, store, member.section_of(member.ids[0]) if member != null else run.section, used)


func _make_section_window() -> void:
	if section_window == null:
		section_window = SectionWindow.new()
		section_window.name = "SectionWindow"
		table.add_child(section_window)
		section_window.setup_for_table(table._left, table._right, table._camera)
		section_window.chosen.connect(_on_section)
		section_window.place_chosen.connect(func(place: Dictionary) -> void:
			if member != null:
				member.place(place["anchor"], place["shift"]))
	section_window.dock = Transform3D(Basis(Vector3.RIGHT, deg_to_rad(-6.0)), Vector3(0.0, Look.WINDOW_HEIGHT, -table.slab_size.y * 0.5 + 0.02))


func _on_section(choice: Dictionary) -> void:
	if run == null:
		return
	if not _for_members.is_empty() and member != null:
		member.set_section(choice)
	else:
		run.set_section(choice)
		table.set_status("%s: pull on lines to make members of them." % choice["section"]["name"])


func show_cut_list() -> void:
	if cut_list == null:
		cut_list = CutListWindow.new()
		cut_list.name = "CutList"
		table.add_child(cut_list)
		cut_list.setup_for_table(table._left, table._right, table._camera, _type, func(id: String) -> String: return table.build.name_of_feature(id))
		cut_list.row_chosen.connect(_light_row)
		editor.geometry_changed.connect(func() -> void:
			if cut_list.is_open():
				cut_list.refresh())
	cut_list.dock = Transform3D(Basis(Vector3.UP, deg_to_rad(42.0)), Vector3(-table.slab_size.x * 0.5 - 0.50, 0.34, 0.10))
	if cut_list.is_open():
		cut_list.close()
	else:
		cut_list.show_for(api, store, editor.part_id)


func _light_row(body_ids: Array) -> void:
	if view != null:
		run.set_focus({})
		view.light(body_ids)
	elif editor.highlight != null and is_instance_valid(editor.highlight) and table.table_copy != null and editor.at_rest():
		editor.highlight.set_set(table.table_copy, body_ids.map(func(id: String) -> Dictionary: return {"kind": "body", "body_id": id, "index": -1, "key": TopologyPick.body_key(id)}))


# The panel.

func options() -> Array:
	if run == null:
		return []
	var open := not busy and not run.closing
	var out := []
	if run.can_retry:
		out.append({"id": "frame_retry", "text": "Try again", "wide": true, "group": "Not saved", "disabled": not open})
	if joint != null:
		out.append_array(joint.rows())
	elif member != null:
		out.append_array(member.rows())
	else:
		out.append_array(_frame_rows(open))
	if joint != null or member != null:
		out.append({"id": "frame_back", "text": "Back to the frame", "group": "The frame", "disabled": not open})
	out.append({"id": "frame_cancel", "text": "Cancel", "group": "The frame", "disabled": not open})
	out.append({"id": "apply", "text": "Done", "group": "The frame", "disabled": not open})
	return out


func _frame_rows(open: bool) -> Array:
	var out := [{"id": "frame_section", "text": "Section: %s" % (run.section["section"]["name"] if not run.section.is_empty() else "choose one"), "wide": true, "group": "New members", "disabled": not open}]
	var one := _one_sketch()
	if one.is_empty():
		out.append({"id": "frame_whole", "text": "Whole sketch", "toggle": true, "held": true, "per_row": 1, "group": "New members", "pressed": run.picking_sketch, "disabled": not open or lines().sketches().is_empty()})
	else:
		out.append({"id": "frame_whole", "text": "Whole sketch" if run.state.whole_source_of(one[0]).is_empty() else "Take sketch out", "group": "New members", "disabled": not open})
	out.append({"id": "frame_gap", "text": "Gap at joints: %s" % Sections.mm_text(run.state.gap()), "group": "All of it", "disabled": not open})
	out.append({"id": "frame_cut_list", "text": "Cut list", "group": "All of it", "disabled": run.answer.is_empty()})
	out.append({"id": "frame_in_world", "text": "Show in the world", "toggle": true, "group": "All of it", "pressed": world.shown})
	var its := layout()
	if its != null:
		var lost := its.lost_sources()
		for id in lost:
			out.append({"id": "lost:%s" % id, "text": "%s: take out" % FrameLayout.lost_words(lost[id]), "wide": true, "group": "Lost lines", "disabled": not open})
	return out


func on_option(id: String) -> void:
	if run == null or busy:
		return
	var what := id.get_slice(":", 0)
	var of := id.substr(what.length() + 1)
	match what:
		"apply": await exit()
		"frame_cancel": await cancel()
		"frame_back": run.set_focus({})
		"frame_retry": run.retry()
		"frame_section", "member_section": ask_section()
		"frame_whole": _whole_sketch_pressed()
		"frame_cut_list": show_cut_list()
		"frame_in_world":
			world.shown = not world.shown
			store.set_in_world(world.shown)
		"frame_gap": _type_number("Gap at every joint (mm)", run.state.gap(), 0.0, func(mm: float) -> void: run.change(run.state.with_gap(mm), "gap"))
		"lost": run.change(run.state.without_source(of))
	if joint != null:
		match what:
			"joint": joint.take(of.to_int())
			"first": joint.put_first(of)
			"joint_retry": joint.load_options()
			"joint_usual": joint.make_usual()
			"joint_like": joint.set_also_others(not joint.also_others)
			"joint_radius": _type_usual("Radius (mm, empty for the usual one)", joint.choice().get("radius"), "radius", 0.001)
			"joint_gap": _type_usual("Gap (mm, empty for the frame's)", joint.choice().get("gap"), "gap", 0.0)
	elif member != null:
		match what:
			"size": member.size(of.to_int())
			"turn": member.turn_by(of.to_float())
			"member_turn": _type_number("Turn (degrees)", FrameState.turn_of(member.choice()), -INF, func(v: float) -> void: member.turn_to(v))
			"member_mirror": member.mirror(not FrameState.mirrored(member.choice()))
			"member_centroid": member.place("centroid", Vector2.ZERO)
			"member_across": _type_number("Shift across (mm)", FrameState.shift_of(member.choice()).x, -INF, func(v: float) -> void:
				member.shift_to(Vector2.AXIS_X, v))
			"member_up": _type_number("Shift up (mm)", FrameState.shift_of(member.choice()).y, -INF, func(v: float) -> void:
				member.shift_to(Vector2.AXIS_Y, v))
			"member_place":
				_make_section_window()
				section_window.ask_place(api, member.section_of(member.ids[0])["section"], member.choice(), member.one_section())
			"go_joint":
				_row_at = null
				run.set_focus({"joint": Array(of.split(","))})
			"member_out": _take_out(member.line_ids())
	editor._update_options()


func _type(title: String, initial: String, done: Callable, mode := "") -> void:
	table.open_keyboard(initial, done, {"title": title} if mode == "" else {"title": title, "mode": mode})


func _type_number(title: String, now: float, least: float, done: Callable) -> void:
	## What is typed is for what is in focus then: a joint or a member that was left meanwhile is not changed.
	var r := run
	var focus := run.focus
	_type(title, Sections.mm_text(now), func(text: String) -> void:
		var typed := text.strip_edges().replace(",", ".")
		if r != run or not FrameState.same_json(focus, run.focus):
			return
		if typed.is_valid_float() and typed.to_float() >= least and is_finite(typed.to_float()):
			done.call(typed.to_float())
		else:
			table.set_status("Enter a number." if least < 0.0 else "Enter a number, zero or more.")
			UiFeedback.haptic(table._right, "error"))


func _type_usual(title: String, now: Variant, key: String, least: float) -> void:
	var r := run
	var focus := run.focus
	_type(title, "" if now == null else Sections.mm_text(now), func(text: String) -> void:
		var typed := text.strip_edges().replace(",", ".")
		if r != run or not FrameState.same_json(focus, run.focus):
			return
		if typed == "" or typed.is_valid_float() and typed.to_float() >= least:
			joint.set_one(key, null if typed == "" else typed.to_float())
		else:
			table.set_status("Enter a number, or nothing for the usual one.")
			UiFeedback.haptic(table._right, "error"))
