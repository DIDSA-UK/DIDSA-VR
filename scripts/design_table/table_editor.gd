extends Node
## What happens on the design table once a part is on it: the laser, the sketch, the features. design_table.gd is the
## console (slab, deck, seating); this is the editing session that rides on it, one per seated part.
##
## States:
##   idle        nothing is on the table (or there is no backend to edit against)
##   pick_plane  the part is on the table and no sketch is open: aim at one of its flat faces or one of the three reference
##               planes and pull the trigger. The face under the laser lights up; on the pick the part turns to lie on the
##               table with that plane flat, and the sketch opens
##   opening     the backend is making the plane and the sketch
##   sketch      a sketch is open: the laser meets the SKETCH SHEET (a plane through the part), snapped, and the trigger
##               places points / picks entities / types dimensions, per the active tool
##   pick_edges  Fillet / Chamfer: aim at the part's edges and pull the trigger to add or remove them
##   pick_faces  Shell: the same with faces (the ones to open)
## Mirror needs no state of its own: it uses plane picking (pick_plane) and, instead of opening a sketch, mirrors the part across the plane or flat face.
##
## Extrude, Fillet and Chamfer are applied from the options row under the tool row; each ends with a fresh mesh of the part
## fetched from the backend, put on the table AND on every arena instance of it.
##
## The laser claims the shared "ui_hover" meta whenever it's on the part or the sheet (unless the deck already did), the same
## protocol every floating panel uses, so a trigger here never also selects something in the arena.

signal state_changed(state: String)
signal _view_settled ## the newest of `_view_asks` is done
signal geometry_changed ## the part's mesh was replaced after an edit
signal view_changed ## only what the table's copy shows changed (Hide / Show, rollback): the part itself did not

const LaserPick := preload("res://scripts/laser_pick.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")
const SketchMath := preload("res://scripts/design_table/sketch_math.gd")
const SketchSession := preload("res://scripts/design_table/sketch_session.gd")
const SketchView := preload("res://scripts/design_table/sketch_view.gd")
const SketchClip := preload("res://scripts/design_table/sketch_clip.gd")
const SketchPicks := preload("res://scripts/design_table/sketch_picks.gd")
const ExtrudePicks := preload("res://scripts/design_table/extrude_picks.gd")
const PartReferences := preload("res://scripts/design_table/part_references.gd")
const SnapResolver := preload("res://scripts/design_table/snap_resolver.gd")
const WokenLines := preload("res://scripts/design_table/woken_lines.gd")
const PlaneMarkers := preload("res://scripts/design_table/plane_markers.gd")
const OriginAxes := preload("res://scripts/design_table/origin_axes.gd")
const Visibility := preload("res://scripts/design_table/visibility.gd")
const PartFeatures := preload("res://scripts/design_table/part_features.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")
const TableSketch3D := preload("res://scripts/design_table/sketch3d/table_sketch.gd")
const TableFrame := preload("res://scripts/design_table/fabrication/table_frame.gd")
const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const AtRest3D := preload("res://scripts/design_table/sketch3d/at_rest.gd")
const AsPicks3D := preload("res://scripts/design_table/sketch3d/as_picks.gd")
const FeatureTools := preload("res://scripts/design_table/features/feature_tools.gd")
const FeaturePreview := preload("res://scripts/design_table/feature_preview.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const TextOptions := preload("res://scripts/design_table/text_options.gd")
const MateHealth := preload("res://scripts/design_table/mate_health.gd")
const DirtyMates := preload("res://scripts/design_table/dirty_mates.gd")
const FaceHighlight := preload("res://scripts/face_highlight.gd")
const SketchSelection := preload("res://scripts/design_table/sketch_selection.gd")
const SelectionActions := preload("res://scripts/design_table/selection_actions.gd")
const SelectionCrumbs := preload("res://scripts/design_table/selection_breadcrumbs.gd")
const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const DimensionPreview := preload("res://scripts/design_table/dimension_preview.gd")
const InputSource := preload("res://scripts/design_table/input_source.gd")
const PointDrag := preload("res://scripts/design_table/point_drag.gd")
const PadLeader := preload("res://scripts/design_table/pad_leader.gd")

const SKETCH_TOOLS := ["line", "rectangle", "circle", "arc", "polygon", "point", "slot", "ellipse", "ellipse_arc", "spline", "text"]
const SelectMenuIds := ["horizontal", "vertical", "parallel", "perpendicular", "equal_length", "collinear", "concentric", "equal_radius", "tangent", "coincident", "merge", "point_on_line", "at_midpoint", "point_on_curve", "fix", "unfix", "construction", "delete", "clear"]
const EDIT_TOOLS := ["trim", "offset"] ## sketch tools that act on a picked entity (not on taps)
const SELECT_TOOL := "select" ## picks any entity; the menu under the tool row says what the selection can do
const CONSTRAIN_TOOLS := ["horizontal", "vertical", "parallel", "perpendicular", "coincident"]
const PICK_STATES := ["pick_edges", "pick_vertices", "pick_faces", "pick_bodies", "pick_curves", "pick_sketch", "pick_origin", "pick_extrude"] ## the states where the laser picks things on the part itself
const PICK_FROM_STATES := ["sketch", "pick_plane", "extrude", "pick_edges", "pick_vertices", "pick_faces", "pick_bodies", "pick_curves", "pick_sketch", "pick_origin", "pick_extrude"] ## where choosing a picking tool is allowed to switch the state
const CURVE_REACH := 0.012 ## world metres around the laser in which a curve of an earlier sketch is picked
const ON_FACE := 0.05 ## mm: a line or axis this near the plane of the face the laser hit lies on it
const ORIGIN_DIRECTIONS := {"x": Vector3(1, 0, 0), "y": Vector3(0, 1, 0), "z": Vector3(0, 0, 1)}
const SIGNED_OPTIONS := ["mb_dx", "mb_dy", "mb_dz", "mb_rot_angle", "g_helix", "g_shift"] ## settings that may be negative or zero (a move along an axis, a helix hand)
const NONNEGATIVE_OPTIONS := ["g_bore", "g_fillet", "g_backlash", "r_backlash", "r_backing", "b_bore", "b_spiral"] ## settings that may be zero (none) but not negative
const REFIT_AT := 0.08 ## how much larger or smaller (a natural logarithm) the part gets before lines of a set thickness are made again, when the zoom rests...
const REFIT_REST_MS := 120
const REFIT_FAR := 0.4 ## ...and while it goes on
const PICK_RANGE := 4.0 ## metres: how far the laser reaches onto the table
const SNAP_RADIUS := 0.012 ## world metres around the laser in which a snap is taken
const DOUBLE_PULL_MS := 500

var table ## design_table.gd
var api ## cad_api.gd, or anything with request(method, path, body) and fetch_bytes(path); null = no backend
var state := "idle"
var session: RefCounted = null ## sketch_session.gd while a sketch is open
var features: RefCounted = null ## part_features.gd
var sketch3d := TableSketch3D.new() ## a 3D sketch on the part, from New 3D sketch to Exit sketch (sketch3d/table_sketch.gd): `session` stays null while one is open
var frame := TableFrame.new() ## a fabrication on the part, from its tile to Done (fabrication/table_frame.gd)
var rest_sketches_3d: Node3D = null ## sketch3d/at_rest.gd: the closed ones, drawn on the copy
var tools: Dictionary = FeatureTools.make_all() ## tool id -> features/feature_tool.gd: what each feature tool shows, does on a pick and sends
var view: Node3D = null ## sketch_view.gd, a child of the table's copy
var repick_point := "" ## a flagged reference point the user is choosing a replacement corner for ("" = not re-picking)
var _repick_queue: Array = [] ## the flagged points still to do, in order
var clip := SketchClip.new() ## clips the copy to the sketch window while a sketch is open, and a part larger than the table to the table (sketch_clip.gd)
var _scale_seen := 0.0 ## metres per mm (see _fit_to_view)
var _scale_msec := 0
var _scale_fitted := 0.0
var markers: Node3D = null ## plane_markers.gd, a child of the table's copy
var origin_axes: Node3D = null ## origin_axes.gd, a child of the copy: the part's origin and axes, shown when the Visibility drawer has them on
var pad_leader: MeshInstance3D = null ## B2: the line from a dropped dimension's number pad to its frozen label
var highlight: Node = null ## this table's own face_highlight.gd (so Mates / Measure never see it)
var part_id := "" ## the PART DEFINITION being edited (every instance of it changes), resolved from the seated node's occurrence
var chosen_face := {} ## {body_id, index} when the sketch is on a face of the part
var chosen_plane := "" ## "XY" | "XZ" | "YZ" when it's on a reference plane
var edges: Array = [] ## picked edge entities (Fillet / Chamfer, Create Plane)
var vertices: Array = [] ## picked vertex entities {kind: "vertex", body_id, index, key} (Create Plane)
var edge_limit := 0 ## how many edges one pick may hold (0 = any number); the oldest goes when it is exceeded
var vertex_limit := 0 ## likewise for vertices
var plane_base2: Dictionary = {} ## the second plane of a midplane (the first is plane_base)
var text_style: Dictionary = SketchSession.TEXT_DEFAULTS.duplicate() ## how the Text tool's next text is made (kept from sketch to sketch)
var text_fonts: Array = [] ## GET /sketch/text-fonts, of the server `_fonts_server` (text_options.gd)
var _fonts_server: Variant = null
var _fonts_asking: Variant = null
var _font_list_open := false ## the Text options are showing the list of fonts
var redo_stack: Array = [] ## what Undo took back, newest last: {kind: "create", type, route, body} (the create request, sent again by Redo: the feature gets a new id) or {kind: "edit", entry} (a Build-tree edit: its new value is put back). Any new action clears it
var created_requests := {} ## id of a feature made here -> {type, route, body}: how to make it again
var feature_stack: Array = [] ## what Undo takes back after the sketch is spent, newest last: the id of a feature made here (taken back by deleting it), or {kind: "edit", id, type, payload} for a value changed in the Build tree (taken back by putting the old value back)
var options := {"boss": true, "flip": false, "new_body": false, "depth": 10.0, "pl_method": "offset", "pl_at": 0.5, "pl_from_end": false, "pl_in_mm": false, "ch_angle_on": false, "ch_angle": 45.0, "ch_flip": false, "ch_mixed": false, "mf_dir": "normal", "mf_ref": {}, "pat_kept": {}, "pat_skip": [], "pat_orient": "rotate_with_pattern", "lo_thin": false, "lo_wall": 2.0, "lo_closed": false, "ext_sym": false, "ext_thin": false, "ext_wall": 2.0, "ext_dir": "outward", "rev_thin": false, "rev_wall": 2.0, "rev_dir": "outward", "ext_draft": false, "ext_angle": 5.0, "ext_draft_out": true, "sw_thin": false, "sw_wall": 2.0, "sw_dir": "outward", "radius": 2.0, "distance": 2.0, "angle": 360.0, "thickness": 2.0, "shell_direction": "inward", "mirror_fuse": false, "plane_offset": 10.0, "plane_flip": false, "ruled": false, "mf_offset": 5.0, "mf_flip": false, "mb_dx": 0.0, "mb_dy": 0.0, "mb_dz": 0.0, "mb_rot_axis": "", "mb_rot_angle": 90.0, "mb_rot_kept": {}, "mb_copy": false, "sb_factor": 1.5, "offset_dist": 5.0, "offset_flip": false, "bool_op": "subtract", "bool_consume": true,
	"pat_type": "rectangular", "pat_dir1": "x", "pat_count1": 3.0, "pat_spacing1": 20.0, "pat_rev1": false, "pat_dir2": "none", "pat_count2": 2.0, "pat_spacing2": 20.0, "pat_rev2": false,
	"pat_count_ang": 4.0, "pat_angle": 360.0, "pat_rev_ang": false, "pat_merge": false, "pat_pick": "bodies"}
var faces: Array = [] ## picked face entities (Shell)
var bodies: Array = [] ## picked body entities {kind: "body", body_id, key} (Pattern, Boolean, Merge...: the laser lights the whole body)
var curve_picks: Array = [] ## picked curves of earlier sketches {kind: "curve", sketch_feature_id, sketch_id, entity_type, entity_id, key} in pick order (Loft sections, Sweep paths, Pattern directions)
var curve_limit := 0 ## how many curves one pick may hold (0 = any number)
var seed_sketches: Array = [] ## Loft: the finished sketches picked as sections, in pick order (feature ids)
var guides: Array = [] ## Loft: the finished guides, each an Array of picked curves (same shape as curve_picks) forming one chain; they shape the surface between the sections
var guide_draft: Array = [] ## the curves picked so far for the guide being built (Done keeps it as a guide, Cancel drops it)
var _guide_return := "" ## the state a guide pick goes back to (pick_sketch, or pick_curves when a loft is being edited); "" = no guide is being picked
var _guide_at := -1 ## the guide that is being mended (it has a line that is gone), or -1 for a new one
var _sketch_picks_loading := false ## the sketches' lines are still being read into `sketch_picks`
var activating_edit := false ## a Build row's Edit is opening the tool (a tool then keeps its own picking, not the seed picking)
var _seed_tool := "" ## the tool the seed was picked for
var picks = ExtrudePicks.new(self) ## Extrude's and Sweep's own picks: end face, direction, profiles (extrude_picks.gd)
var _targets_return := "" ## the state Targets goes back to (pick_sketch, or pick_curves for a Sweep)
var seed_sketch := "" ## the finished sketch picked as the seed of the active tool (Extrude with no sketch open): its feature id
var rest_sketches: Node3D = null ## sketch_picks.gd, a second one: the finished sketches the Visibility model shows, drawn on the copy at rest
var _rest_signature := ""
var _view_shown := [0, false] ## the last of `_view_asks` that is done, and whether it is on the table
var _view_asks := 0 ## counts what the table's copy was given to show: an answer that comes after something newer is not put on it
var _rest_version := 0 ## bumped when a sketch may have changed (the part was rebuilt, a sketch was left): the lines are read again
var _rest_token := 0
var _world_version := 0 ## the `_rest_version` whose sketches the parts in the world have
var _rest_read := "" ## the signature `rest_sketches` was read for
var sketch_picks: Node3D = null ## sketch_picks.gd while curves are being picked: the lines and curves of the finished sketches, on the copy
var preview := FeaturePreview.new() ## the translucent result before Apply
var preview_enabled := true ## off: nothing is created or drawn until Apply
var preview_feature_id := "" ## the feature an eager preview created (PATCHed as the settings change, deleted on Cancel, kept by Apply)
var _preview_running := false
var _preview_again := false
var editing: Dictionary = {} ## a feature opened from its Build row in its own tool: {id, type, original (the row)}; Apply PATCHes it, Undo puts the old values back
var plane_base: Dictionary = {} ## what Create Plane offsets from: {fixed} | {face} | {plane_feature_id, plane}
var body_limit := 0 ## how many bodies one pick may hold (0 = any number); a pick over the limit replaces the oldest
var revolve_axis_sketch := "" ## the sketch (its own id) the picked axis line is in, "" = the profile's own sketch
const ORIGIN_AXIS_PREFIX := "origin:" ## O5b: a `revolve_axis` of "origin:z" is the part's Z axis (an Origin axis picked in 3D), not a sketch line's id
var revolve_axis := "": ## the id of the sketch line Revolve spins the profile about, or "origin:x" / "origin:y" / "origin:z" (an Origin axis picked in 3D, O5b); "" = not picked yet
	set(v):
		revolve_axis = v
		_light_origin_axes() # (the lit Origin axis follows it, also when it is cleared)
var _origin_return := "" ## the state `pick_origin` returns to (Move Face's face picking): a tool that wants ONE origin axis from 3D (start_origin_pick) puts the laser on the origin until it has it
var fixing: Dictionary = {} ## a flagged Build row being mended (begin_fix): {feature_id, type, kind ("edge" | "face"), paths, state_before}: the laser picks one replacement per path on the part as the feature saw it, then Apply fix
var selection_first := true ## T6: a pull on the part (no tool chosen) SELECTS what it lights and the selection drawer offers what can be done with it; false: the older pull-on-a-face-starts-a-sketch
var part_selection: Array = [] ## T6: what is selected on the part with no tool chosen: face / edge / vertex / body entities ({kind, body_id, index, key, planar})
var _selected_build: Dictionary = {} ## T6: a Build tree row selected as a "sketch" or "feature" selection (the drawer's actions for it): {kind, feature_id, ...} or {}
var hover_part_entity := {} ## T5: the face, edge or vertex of the part the laser is on with no tool chosen (T6 selects it); {} when none
var _hover_annotation := {} ## T5: the dimension label or constraint glyph under the laser: {kind, id} or {}
var _last_pull := {"key": "", "ms": 0} ## the last pull on a label: a second one on the same dimension inside DOUBLE_PULL_MS opens the number pad
var hovering := false ## the laser is on the part or the sheet this frame, and this editor holds the claim
var dim_flow := DimensionPreview.new() ## S5: the Dimension tool's preview / choose / drop flow (one candidate at the laser; F7: every candidate at once)
var _dim_shown: Dictionary = {} ## the candidate the preview last drew
var _dim_last_uv: Variant = null ## where the laser was when it was drawn (null: draw it again)

var _label_hold: Dictionary = {} ## the trigger held on something Select can drag: {kind: "label" (F5, S6: id, press (sketch mm), was_selected, dragging, place) | "point" (F6, S10: id, press, dragging, pinned)}; one pull and let go leaves it a plain pull
var input_source := InputSource.DEFAULT ## S7: which source points (hit sizes: input_source.gd)
const BUSY_NOTE := "The sketch is still saving: hold on a moment, then try again."
var drag_redraw_ms: Array = [] ## F3: what each frame of the point drag in progress spent redrawing the sketch (ms, after the projector's answer was laid over the points; the headless number has no GPU cost in it)
var point_drag := PointDrag.new() ## S10: the sketch-point drag in progress (its projector calls run off the main thread; `synchronous` for tests)
var _hover_uv: Variant = null
var _snap: Dictionary = {}
var _hover_entity: Dictionary = {}
var _aids_shown := false
var _keep_shown := "" ## the point Merge would keep, as last ringed and named on the status line
var _stack_hint := false ## the status line is saying that two points lie on top of each other under the laser
var _woken := WokenLines.new() ## the lines the laser has passed over while the Line tool is active: what a new line may be inferred parallel / perpendicular to
var _hover_plane := ""
var _hover_face: Dictionary = {}
var part_refs: RefCounted = null ## part_references.gd: the part's vertices and edges projected onto the sketch plane (null if they can't be used)
var _sheet_vertices: Array = []
var _last_view_key := ""
var _orient_tween: Tween = null
var _opened_revision := 0 ## the sketch session's revision when the sketch was opened
var _menu_key := ""
var _state_shown := "" ## the constraint summary the status line last carried
var _canvas_msec := 0 ## when the drawing was last rebuilt for a zoom
var _canvas_stale := false ## a zoom has changed the part's scale since the drawing was last rebuilt
var _edited_nodes: Array = [] ## the arena nodes the last refresh updated: every instance of the part


func setup(p_table, p_api) -> void:
	table = p_table
	api = p_api
	features = PartFeatures.new(Callable(self, "_call"))
	sketch3d.setup(self, table)
	frame.setup(self, table)
	table._right.button_pressed.connect(_on_right_pressed)
	table._right.button_released.connect(_on_right_released)
	geometry_changed.connect(func() -> void: _rest_version += 1)
	pad_leader = PadLeader.new()
	pad_leader.name = "PadLeader"
	pad_leader.active_fn = func() -> bool: return session != null and dim_flow.stage == "pad" and table.keyboard_open()
	pad_leader.from_point = func() -> Variant: return table.keyboard_top_centre()
	pad_leader.to_point = func() -> Variant: return view.dimension_preview_world_point() if view != null else null
	pad_leader.light_label = func(on: bool) -> void:
		if view != null:
			view.light_dimension_preview(on)
	table.add_child(pad_leader)


func _call(method: int, path: String, body) -> Dictionary:
	## The api Callable the sketch session and the feature calls share. A missing backend is an ordinary failed call.
	if api == null:
		return {"ok": false, "code": 0, "json": null, "error": "no backend configured"}
	return await api.request(method, path, body)


func set_state(new_state: String) -> void:
	if state == new_state:
		return
	if state == "pick_curves" and sketch_picks != null and is_instance_valid(sketch_picks):
		if _sketch_picks_loading:
			sketch_picks.queue_free() # stops the load, which would go on adding the rest
			sketch_picks = null
		else:
			sketch_picks.clear() # leaving curve picking: the earlier sketches' lines go from the part (a tool that switches between picking kinds keeps its picks)
	var was_sketching := state == "sketch"
	if state == "pick_extrude":
		picks.close()
	if new_state == "sketch":
		picks.info = {} # the sketch may change now: its profile answer is asked again
	if state == "pick_sketch":
		_end_sketch_pick(new_state)
	state = new_state
	state_changed.emit(state)
	_update_options()
	if was_sketching:
		sketch_changed() # a sketch was just left: it may have changed
	if table != null and table.build != null:
		sync_rest_sketches.call_deferred()


# --- Lifecycle ------------------------------------------------------------------------

func on_seated() -> void:
	## A part has just been put on the table. Finds which PART it is (the node only names the assembly that owns the
	## occurrence), then opens plane picking.
	_reset()
	_world_version = _rest_version
	var copy: MeshInstance3D = table.table_copy
	var aabb: AABB = table.part_box()
	var extent := aabb.size.length() * 1.25
	markers = PlaneMarkers.new()
	markers.name = "PlaneMarkers"
	copy.add_child(markers)
	markers.setup(extent, aabb.get_center(), table.fit_scale)
	origin_axes = OriginAxes.new()
	origin_axes.name = "OriginAxes"
	copy.add_child(origin_axes)
	origin_axes.setup(extent * 0.6, table.fit_scale)
	sync_plane_markers()
	highlight = FaceHighlight.new()
	highlight.name = "EditHighlight"
	highlight.close_up = true
	table.add_child(highlight)
	if api == null or not api.is_configured():
		set_state("idle")
		table.set_status("Editing needs the DIDSA-CAD backend, and none is configured.")
		return
	set_state("opening")
	table.set_status("Looking up the part...")
	var node: Node3D = table.seated
	var found: String = await resolve_definition(str(node.get_meta("owner_part_id", "")), str(node.get_meta("occurrence_id", "")))
	if table.seated != node or table.table_copy == null:
		return # lifted or closed while we were asking
	if found.begins_with("!"):
		var message := found.substr(1)
		table.return_part()
		table.set_status(message)
		return
	part_id = found
	set_state("pick_plane")
	_say_pick_plane()


func resolve_definition(owner_id: String, occurrence_id: String) -> String:
	## The id of the PART an arena node shows. A node's "owner_part_id" is the assembly that holds it, not the part itself
	## (the glb doesn't name that), so it's looked up through the owner's occurrences. Returns "!reason" if it can't be edited
	## here: an assembly of other parts, or no part behind it.
	var definition := owner_id # root content: the owner's own geometry
	if occurrence_id != "":
		var rows := await _occurrence_rows(owner_id)
		definition = str(rows.get(occurrence_id, ""))
		if definition == "":
			return "!That placed part doesn't point at a part the backend can edit."
	var children: Dictionary = await _call(HTTPClient.METHOD_GET, "/document/parts/%s/occurrences" % definition, null)
	if children["ok"] and children["json"] is Array and not (children["json"] as Array).is_empty():
		return "!That is an assembly of other parts. Put one of its parts on the table instead."
	return definition


func _occurrence_rows(owner_id: String) -> Dictionary:
	## occurrence id -> the part definition it places, for one owner.
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/document/parts/%s/occurrences" % owner_id, null)
	var rows := {}
	if r["ok"] and r["json"] is Array:
		for occ in r["json"]:
			var resolved = occ.get("resolved_part_id")
			rows[str(occ.get("id", ""))] = str(resolved) if resolved != null else ""
	return rows


func arena_nodes_of(definition_id: String) -> Array:
	## Every arena node that shows this part, wherever it is placed.
	var out: Array = []
	var cache := {}
	for node in table.get_tree().get_nodes_in_group("grabbable_parts"):
		if not (node is MeshInstance3D) or not node.has_meta("owner_part_id"):
			continue
		var owner_id := str(node.get_meta("owner_part_id"))
		var occurrence_id := str(node.get_meta("occurrence_id", ""))
		var found := owner_id
		if occurrence_id != "":
			if not cache.has(owner_id):
				cache[owner_id] = await _occurrence_rows(owner_id)
			found = str((cache[owner_id] as Dictionary).get(occurrence_id, ""))
		if found == definition_id:
			out.append(node)
	return out


func on_cleared() -> void:
	## The part left the table (lifted, or the table closed).
	_reset()
	set_state("idle")


func _reset() -> void:
	sketch3d.leave()
	frame.leave()
	rest_sketches_3d = null # (a child of the copy, which goes)
	cancel_preview()
	_clear_editing()
	if _orient_tween and _orient_tween.is_valid():
		_orient_tween.kill()
	clip.end()
	repick_point = ""
	_repick_queue.clear()
	point_drag.cancel()
	point_drag.wait_all()
	_label_hold = {}
	session = null
	part_id = "" # no part behind the table now: nothing keyed on it (the Build tree) may read from the backend
	view = null
	markers = null
	origin_axes = null
	_rest_token += 1
	_rest_signature = ""
	if rest_sketches != null and is_instance_valid(rest_sketches):
		rest_sketches.queue_free()
	rest_sketches = null
	if highlight != null and is_instance_valid(highlight):
		highlight.queue_free()
	highlight = null
	chosen_face = {}
	chosen_plane = ""
	revolve_axis = ""
	revolve_axis_sketch = ""
	edges.clear()
	faces.clear()
	feature_stack.clear()
	hovering = false
	_hover_uv = null
	_snap = {}
	_hover_entity = {}
	_hover_plane = ""
	_hover_face = {}
	_sheet_vertices.clear()
	_last_view_key = ""
	redo_stack.clear()
	created_requests.clear()
	table.ui.set_undo_enabled(false)
	table.ui.set_redo_enabled(false)
	table.ui.set_options([])
	table.ui.set_sketching(false)


func _say_pick_plane() -> void:
	if table.is_blank():
		table.set_status("%s is empty. Aim at one of the three reference planes and pull the trigger to sketch on it." % table.seated.name)
		load_server_features()
		return
	table.set_status("Aim at a flat face or a reference plane and pull the trigger to sketch on it.")
	load_server_features()


func load_server_features() -> void:
	## Extrude and Sweep offer only what the backend's /health lists.
	if api != null and api.has_method("load_api_features"):
		await api.load_api_features()
		_update_options()
	if table != null and table.ui != null:
		table.ui.set_has_sketch_3d(sketch3d.can_start())


func server_has(feature: String) -> bool:
	return api != null and api.has_method("has_api_feature") and api.has_api_feature(feature)


func reset_feature_picks() -> void:
	## What Extrude and Sweep picked for ONE feature (end, direction, profiles, a negative wall an Edit loaded) does not carry to the next.
	for key in ["ext_was_end", "ext_was_start", "ext_was_stop", "ext_end", "ext_side", "ext_both", "ext_end_ref", "ext_along", "ext_wall_sign", "ext_profiles", "ext_profiles_orig", "sw_profiles", "sw_profiles_orig"]:
		options.erase(key)


# --- Per frame ----------------------------------------------------------------------------

func _process(_delta: float) -> void:
	hovering = false
	if not table.is_open() or table.table_copy == null:
		return
	_fit_to_view()
	var origin: Vector3 = table._right.global_position
	var dir: Vector3 = -table._right.global_transform.basis.z.normalized()
	match state:
		"idle":
			_hover_part(origin, dir) # T5: no tool chosen, no sketch: what the laser would pick on the part lights
		"pick_plane":
			_hover_pick_plane(origin, dir)
		"sketch_3d":
			sketch3d.hover()
		"fabrication":
			frame.hover()
		"sketch":
			_follow_window()
			if view != null and is_instance_valid(view):
				view.refresh_references()
			_settle_canvas()
			_hover_sketch(origin, dir)
		"pick_edges":
			_hover_edges(origin, dir)
		"pick_vertices":
			_hover_vertices(origin, dir)
		"pick_faces":
			_hover_faces(origin, dir)
		"pick_bodies":
			_hover_bodies(origin, dir)
		"pick_curves":
			_hover_curves(origin, dir)
		"pick_sketch":
			_hover_sketch_pick(origin, dir)
		"pick_origin":
			_hover_origin(origin, dir)
		"pick_extrude":
			picks.hover(origin, dir)
	if origin_axes != null and is_instance_valid(origin_axes):
		origin_axes.set_picking(origin_pick_wanted()) # O5b: the Origin shows (unless the user hid it on purpose) while a feature wants one of its axes
		if not origin_pick_wanted() or str(_hover_face.get("origin_axis", "")) == "":
			origin_axes.set_hover("")
	if state != "pick_plane" and picks.kind != "end" and markers != null and not sketch3d.is_picking_plane():
		markers.set_hover("")


func lit_box() -> Variant:
	## A box round what is selected, in the part's mm, or null.
	return highlight.lit_box(table.table_copy) if highlight != null and is_instance_valid(highlight) else null


func _fit_to_view() -> void:
	## What is drawn on the part beside itself keeps its size in the world however large the part is shown, and can only be pointed at where it is not cut off.
	var scale: float = table.effective_scale()
	if scale <= 0.0:
		return
	var cut = clip.box.seen_from(table.table_copy.global_transform) if clip.active and clip.box != null else null
	if markers != null and is_instance_valid(markers):
		markers.fit(scale, table.part_box().get_center() if cut == null else cut.middle())
		markers.cut = cut
	if origin_axes != null and is_instance_valid(origin_axes):
		origin_axes.fit(scale)
		origin_axes.cut = cut
	var curves := [rest_sketches, sketch_picks, picks.profile_node].filter(func(n) -> bool: return is_instance_valid(n))
	preview.fit(scale)
	# Lines that are tubes are made again, so not in every frame of a zoom: when it rests, or has come far.
	if scale != _scale_seen:
		_scale_seen = scale
		_scale_msec = Time.get_ticks_msec()
	if _scale_fitted <= 0.0:
		_scale_fitted = scale
	var far := absf(log(scale / _scale_fitted))
	if far > REFIT_FAR or (far > REFIT_AT and Time.get_ticks_msec() - _scale_msec > REFIT_REST_MS):
		_scale_fitted = scale
		for node in curves:
			node.refit()
		highlight.refit(table.table_copy)
		table.ghost.refit()
		clip.reconcile() # (what was made new is cut before it is drawn)


func _claim(distance: float) -> bool:
	## Takes the laser for the part / sheet, unless something else (the deck, a window) already has this frame.
	var right: XRController3D = table._right
	if right.get_meta("ui_hover", false):
		return false
	right.set_meta("ui_hover", true)
	right.set_meta("ui_hit_distance", distance)
	return true


func _copy_ray(origin: Vector3, dir: Vector3) -> Dictionary:
	if clip.active and clip.box != null:
		return LaserPick.ray_in(table.get_world_3d(), clip.box, origin, dir, PICK_RANGE, table.TABLE_LAYER)
	return LaserPick.ray(table.get_world_3d(), origin, dir, PICK_RANGE, func(part: Node3D) -> int:
		return LaserPick.HIT if part == table.table_copy else LaserPick.BLOCK, table.TABLE_LAYER)


func _hover_pick_plane(origin: Vector3, dir: Vector3) -> void:
	var face_hit := _copy_ray(origin, dir)
	var face_distance: float = face_hit.get("distance", INF) if not face_hit.is_empty() else INF
	var plane_hit := {}
	var plane_distance := INF
	if markers != null:
		var to_local: Transform3D = table.table_copy.global_transform.affine_inverse()
		var local_origin := to_local * origin
		var local_dir := to_local.basis * dir
		plane_hit = markers.intersect(local_origin, local_dir)
		if not plane_hit.is_empty():
			plane_distance = origin.distance_to(table.table_copy.global_transform * (plane_hit["point"] as Vector3))
	_hover_plane = ""
	_hover_face = {}
	if face_distance <= plane_distance and not face_hit.is_empty():
		_hover_face = TopologyPick.face_entity(table.table_copy, int(face_hit.get("face_index", -1)))
	elif not plane_hit.is_empty():
		_hover_plane = str(plane_hit["plane"])
	var nearest := minf(face_distance, plane_distance)
	hovering = nearest < INF and _claim(nearest)
	if not hovering:
		_hover_face = {}
		_hover_plane = ""
	if markers != null:
		markers.set_hover(_hover_plane)
	# T5: what lights is what the laser would pick on the part (a corner or an edge when it is close to one, else the face); a sketch plane is still picked by
	# its face (_hover_face), so the edge or corner shown here is for the eye until T6's selection takes it
	var lit: Dictionary = LaserPick.entity_for(table.table_copy, face_hit, origin) if (not _hover_face.is_empty() and hovering) else {}
	hover_part_entity = lit
	highlight.set_hover_entity(table._right, table.table_copy, lit if not lit.is_empty() else _hover_face)


func _hover_part(origin: Vector3, dir: Vector3) -> void:
	## T5: the no-tool hover on the part (state idle: no sketch open, no tool choosing). The face, edge or vertex under the laser lights, with the reach rules
	## the feature pick states use (topology_pick.gd: a corner or an edge wins when the laser is close to one). The ray test only runs against the part's own
	## collider, so nothing costs anything while the laser is elsewhere.
	var hit := _copy_ray(origin, dir)
	_hover_face = {}
	hover_part_entity = {}
	if hit.is_empty():
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	# (no claim of the laser here: this state is "no backend", where nothing on the part can be edited, so the table's own hand handling
	# (table_manip.gd's engagement) must not be told the laser belongs to the editor; the plane-picking state, which can edit, does claim)
	hover_part_entity = LaserPick.entity_for(table.table_copy, hit, origin)
	_hover_face = hover_part_entity
	highlight.set_hover_entity(table._right, table.table_copy, hover_part_entity)


func _reach_mm(what: String) -> float:
	## A hit size of the current input source ("pick" or "ghost", input_source.gd) in sketch millimetres.
	return InputSource.value(input_source, what) / view.canvas_scale


func set_input_source(source: String) -> void:
	## S7: "controller" (default) or "hand": the hit sizes follow. Nothing selects "hand" until hand tracking lands.
	if not InputSource.SOURCES.has(source):
		return
	input_source = source
	if view != null:
		view.input_source = source
		_refresh_view()


func _hover_sketch(origin: Vector3, dir: Vector3) -> void:
	_hover_uv = null
	_hover_entity = {}
	_hover_annotation = {}
	if session == null or view == null:
		return
	var uv: Variant = _sheet_hit(origin, dir)
	if not _label_hold.is_empty():
		intent_drag_move(uv) # F5 / F6: the trigger is held on a label or a point: the laser drags it
	if uv == null:
		view.set_annotation_hover("")
		view.set_cursor(null)
		view.set_preview("", [], null)
		view.set_reference_hover({})
		_clear_aids()
		return
	var copy_xf: Transform3D = table.table_copy.global_transform
	var plane: Dictionary = session.plane
	var hit_world: Vector3 = copy_xf * SketchMath.from_sheet(uv, plane)
	hovering = _claim(origin.distance_to(hit_world))
	if not hovering:
		view.set_annotation_hover("")
		view.set_cursor(null)
		return
	_hover_uv = uv
	var radius_mm: float = SNAP_RADIUS / view.canvas_scale # the snap and pick reaches are a size in the world: they shrink in sketch mm as you zoom in
	var tool: String = table.active_tool
	if tool != SELECT_TOOL:
		view.set_annotation_hover("") # only the no-tool / Select state picks labels
	if SKETCH_TOOLS.has(tool):
		var line_start: Variant = null
		var now_ms := Time.get_ticks_msec()
		if tool == "line":
			var passed: Dictionary = session.nearest_entity(uv, _reach_mm("pick"), ["line"])
			if not passed.is_empty():
				_woken.touch(str(passed["id"]), now_ms) # passing over a line wakes it: the next line may be parallel / perpendicular to it
		else:
			_woken.clear()
		var snap_opts := {"infer": table.infer_enabled, "woken": _woken.active(now_ms)}
		if tool == "line" and session.pending.size() == 1:
			var first: Dictionary = session.pending[0]
			var first_id := str(first.get("id", ""))
			line_start = session.points.get(first_id, first.get("uv"))
			snap_opts["start_id"] = first_id
			snap_opts["chain_first"] = session.chain_first if session.chain_first != first_id else ""
		else:
			snap_opts["align"] = SnapResolver.aligns_tap(tool, session.circle_method, session.rect_method, session.pending.size())
			if (tool == "circle" and session.circle_method == "centre" or tool == "arc") and session.pending.is_empty():
				snap_opts["concentric"] = true # a new centre near another circle's or arc's centre is put on it and held concentric
		_snap = SnapResolver.resolve(uv, session, radius_mm, table.snap_enabled, _sheet_vertices, line_start, part_refs, snap_opts)
		view.set_cursor(_snap["uv"], str(_snap["kind"]))
		view.set_reference_hover(_snap.get("ref", {}))
		var taps: Array = session.pending.map(func(p): return session.points.get(str(p.get("id", "")), p["uv"]))
		view.set_preview(session.preview_id(), taps, _snap["uv"], session.polygon_sides)
		var inferred: Dictionary = _snap.get("infer", {})
		view.set_inference(_snap["uv"], _snap.get("marker"), inferred)
		var woken_segments: Array = []
		for woken_id in _woken.active(now_ms):
			var woken_line: Dictionary = session.lines.get(woken_id, {})
			if not woken_line.is_empty() and session.points.has(woken_line["a"]) and session.points.has(woken_line["b"]):
				woken_segments.append([session.points[woken_line["a"]], session.points[woken_line["b"]]])
		view.set_aids(woken_segments, _snap.get("guides", []))
		_aids_shown = true
		# what the line is about to be held to (a circle it is tangent to, the line it is parallel to) is lit the way a hovered entity is
		var inferred_target: Dictionary = inferred.get("target", {})
		_hover_entity = {"kind": str(inferred_target["kind"]), "id": str(inferred_target["id"])} if not inferred_target.is_empty() else {}
		var target_key := "%s:%s" % [_hover_entity.get("kind", ""), _hover_entity.get("id", "")]
		if target_key != _last_view_key:
			_last_view_key = target_key
			_refresh_view()
	elif CONSTRAIN_TOOLS.has(tool) or tool == "dimension" or tool == SELECT_TOOL or tool == "revolve" or EDIT_TOOLS.has(tool):
		_clear_aids()
		var pick_mm: float = _reach_mm("pick")
		var kinds: Array = ["point", "line", "circle", "arc", "ellipse", "ellipse_arc", "spline", "text"]
		if tool in ["horizontal", "vertical", "parallel", "perpendicular", "revolve"]:
			kinds = ["line"]
		if EDIT_TOOLS.has(tool):
			kinds = ["line", "circle", "arc"] if tool == "trim" else ["line", "arc"]
		_hover_entity = session.nearest_entity(uv, pick_mm, kinds) if repick_point == "" else {}
		if tool == SELECT_TOOL and repick_point == "":
			# T5: a dimension label or constraint glyph under the laser wins over the geometry beside it (a label is small and sits near its line)
			_hover_annotation = view.annotation_near(uv, pick_mm * 0.35)
			if not _hover_annotation.is_empty():
				if _point_beats_annotation():
					_hover_annotation = {} # S10: a point nearer the laser than the label's centre (a tie goes to the point) is the hit; any other geometry still gives way to a label
				else:
					_hover_entity = {}
		view.set_annotation_hover("%s:%s" % [_hover_annotation["kind"], _hover_annotation["id"]] if not _hover_annotation.is_empty() else "")
		if repick_point == "" and "point" in kinds and str(_hover_entity.get("kind", "")) != "point" and part_refs != null and session.references_ok and tool != "revolve":
			var corner: Dictionary = part_refs.pick(uv, pick_mm, ["point"]) # a point beats a line it is on, and the part's own corner or hole centre is a point (the sketch's helper for it is hidden)
			if not corner.is_empty():
				_hover_entity = corner
		if repick_point != "" and part_refs != null:
			_hover_entity = part_refs.pick(uv, pick_mm, ["point"]) # re-picking: only the part's own corners and hole centres, whatever the sketch has there
		if _hover_entity.is_empty() and repick_point == "" and part_refs != null and session.references_ok and tool != "revolve":
			_hover_entity = part_refs.pick(uv, pick_mm, kinds) # nothing of the sketch there: the part's own corner or edge, to dimension to
		view.set_cursor(uv, "hover" if not _hover_entity.is_empty() else "free")
		view.set_preview("", [], null)
		if tool == SELECT_TOOL:
			_update_stack_hint(pick_mm)
		if tool == "dimension":
			_update_dimension_preview(uv)
		var key := "%s:%s:%s" % [_hover_entity.get("kind", ""), _hover_entity.get("id", ""), str(_hover_entity.get("ref", {}))]
		if key != _last_view_key:
			_last_view_key = key
			view.set_reference_hover(_hover_entity.get("ref", {}))
			_refresh_view() # the drawing is rebuilt only when what's under the laser changes
	else:
		_clear_aids()
		view.set_cursor(uv, "free")
		view.set_preview("", [], null)


func _update_stack_hint(pick_mm: float) -> void:
	## Two points on top of each other cannot be told apart by looking: say so while the laser is on them, so it is clear to pull twice.
	var stacked := 0
	if str(_hover_entity.get("kind", "")) == "point":
		stacked = session.points_stacked_at(str(_hover_entity["id"]), pick_mm * 0.25)
	if stacked >= 2 and not _stack_hint:
		_stack_hint = true
		table.set_status("%d points here. Pull twice to pick both." % stacked)
	elif stacked < 2 and _stack_hint:
		_stack_hint = false
		table.set_status(_sketch_hint())


func _clear_aids() -> void:
	## The woken lines, the alignment guides and the inference glyph belong to the drawing tools: gone with them.
	if _aids_shown:
		_aids_shown = false
		view.set_aids([], [])
		view.set_inference(null, null, {})
	_woken.clear()


func _sheet_hit(origin: Vector3, dir: Vector3) -> Variant:
	## Where the laser meets the sketch window, as the sketch's (u, v) in mm, or null if it misses or is outside the window.
	var copy_xf: Transform3D = table.table_copy.global_transform
	var plane: Dictionary = session.plane
	var normal_w: Vector3 = (copy_xf.basis * (plane["n"] as Vector3)).normalized()
	var point_w: Vector3 = copy_xf * (plane["origin"] as Vector3)
	var hit: Variant = SketchMath.ray_plane(origin, dir, point_w, normal_w)
	if hit == null or origin.distance_to(hit) > PICK_RANGE:
		return null
	var uv := SketchMath.to_sheet(copy_xf.affine_inverse() * (hit as Vector3), plane)
	if not view.contains(uv):
		return null
	return uv


func _hover_faces(origin: Vector3, dir: Vector3) -> void:
	var hit := _copy_ray(origin, dir)
	_hover_face = {}
	if hit.is_empty():
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	hovering = _claim(float(hit["distance"]))
	if not hovering:
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	_hover_face = TopologyPick.face_entity(table.table_copy, int(hit.get("face_index", -1)))
	highlight.set_hover_entity(table._right, table.table_copy, _hover_face)


func _hover_bodies(origin: Vector3, dir: Vector3) -> void:
	var hit := _copy_ray(origin, dir)
	_hover_face = {}
	if hit.is_empty():
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	hovering = _claim(float(hit["distance"]))
	if not hovering:
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	_hover_face = TopologyPick.body_entity(table.table_copy, int(hit.get("face_index", -1)))
	highlight.set_hover_entity(table._right, table.table_copy, _hover_face)


func origin_pick_wanted() -> bool:
	## O5b (docs/origin-scope.md section 10): the laser may pick the part's own Origin axis now - Revolve choosing its axis (the profile is picked), Pattern choosing its direction or
	## axis, or a tool that asked for one (Move Face, Move Body: start_origin_pick). A feature can only use its OWN part's Origin (owner decision D5), which is the one drawn here.
	if state == "pick_origin":
		return true
	if state == "pick_sketch" and table.active_tool == "revolve" and seed_sketch != "" and session == null:
		return true
	if state == "pick_extrude" and picks.kind == "along":
		return true
	return state == "pick_curves" and table.active_tool == "pattern"


func _origin_under_laser(origin: Vector3, dir: Vector3) -> Dictionary:
	## {item, distance} (world metres along the ray) of the Origin AXIS the laser is on, or {}: every pick here wants a direction or an axis, so the Origin point never counts.
	if origin_axes == null or not is_instance_valid(origin_axes) or table.table_copy == null:
		return {}
	var to_local: Transform3D = table.table_copy.global_transform.affine_inverse()
	var found: Dictionary = origin_axes.pick(to_local * origin, to_local.basis * dir)
	if found.is_empty() or str(found["item"]) == "origin":
		return {} # (every pick here wants a DIRECTION: the point is no axis)
	return {"item": str(found["item"]), "distance": origin.distance_to(table.table_copy.global_transform * (found["point"] as Vector3))}


func _origin_entity(item: String) -> Dictionary:
	## What a hover or a pick of an Origin axis is, shaped like a picked curve so a tool that takes lines (Pattern) keeps it with them: {kind "curve", origin_axis, key}.
	return {"kind": "curve", "origin_axis": item, "sketch_feature_id": "", "sketch_id": "", "entity_type": "line", "entity_id": "", "key": "origin:%s" % item}


func _hover_origin(origin: Vector3, dir: Vector3) -> void:
	## The state `pick_origin`: the laser picks an Origin axis or a line of a 3D sketch, and nothing else (Move Face's direction, Move Body's rotation axis).
	_hover_face = {}
	var found := _origin_under_laser(origin, dir)
	var line := _line_3d_under_laser(origin, dir)
	if not line.is_empty() and (found.is_empty() or float(line["distance"]) < float(found["distance"])):
		found = line
	hovering = not found.is_empty() and _claim(float(found["distance"]))
	highlight.set_hover_entity(table._right, table.table_copy, line if hovering and found == line else {})
	if not hovering:
		origin_axes.set_hover("")
		return
	if found == line:
		_hover_face = line
		origin_axes.set_hover("")
		return
	_hover_face = {"kind": "origin", "origin_axis": str(found["item"]), "key": "origin:%s" % str(found["item"])}
	origin_axes.set_hover(str(found["item"]))


func start_origin_pick() -> void:
	## A tool wants ONE Origin axis from 3D: the laser leaves what it was picking (faces, a body) for the axes until one is pulled, or it is called off. What was picked stays.
	if state == "pick_origin":
		end_origin_pick() # (pressing "Pick axis" again calls it off: the faces or the body come back)
		table.set_status("Axis pick called off.")
		return
	if not state in PICK_FROM_STATES or origin_axes == null or not is_instance_valid(origin_axes):
		return
	_origin_return = state
	set_state("pick_origin")
	table.set_status("Aim at the X, Y or Z axis of the part's Origin%s and pull the trigger." % (", or a line of a 3D sketch," if is_instance_valid(rest_sketches_3d) and not _usable_3d(rest_sketches_3d.lines).is_empty() else ""))


func end_origin_pick() -> void:
	if state == "pick_origin":
		var back := _origin_return if _origin_return != "" else "pick_plane"
		_origin_return = ""
		set_state(back)
		_refresh_lit()


func _pick_origin() -> void:
	## The trigger in `pick_origin`: the tool takes the axis (feature_tool.on_origin_pick) and the laser goes back to what it was picking.
	var picked := _hover_face
	if str(picked.get("kind", "")) != "origin" and not picked.has("in_3d"):
		return
	end_origin_pick()
	var feature_tool = tools.get(table.active_tool)
	if feature_tool != null and picked.has("in_3d"):
		feature_tool.on_line_pick(self, AsPicks3D.axis_ref(picked))
		_refresh_lit()
	elif feature_tool != null:
		feature_tool.on_origin_pick(self, str(picked["origin_axis"]))
		_refresh_lit()
	_update_options()
	schedule_preview()


func _usable_3d(picks_3d: Array) -> Array:
	## Lines or points of 3D sketches (as_picks.gd) without those of a sketch that comes after the edited feature: the backend refuses them.
	var at: int = -1 if editing.is_empty() else table.build.index_of(str(editing["id"]))
	return picks_3d if at < 0 else picks_3d.filter(func(one: Dictionary) -> bool: return table.build.index_of(one["sketch_feature_id"]) < at)


func _line_3d_under_laser(origin: Vector3, dir: Vector3) -> Dictionary:
	## The line of a closed 3D sketch that the laser is on, of those that are drawn at rest, or {}.
	if rest_sketches_3d == null or not is_instance_valid(rest_sketches_3d):
		return {}
	return SketchPicks.nearest_of(_usable_3d(rest_sketches_3d.lines), table.table_copy, origin, dir, CURVE_REACH)


func _not_taken_3d(what := "line") -> void:
	## The active tool can do nothing with a line or a point of a 3D sketch: says so, by its name.
	var tool_def = table.registry.tool_def(table.active_tool)
	var feature_tool = tools.get(table.active_tool)
	var press: String = feature_tool.line_button(self) if feature_tool != null and what == "line" and state != "pick_sketch" else ""
	table.set_status("%s does not take a %s of a 3D sketch here." % [tool_def.label if tool_def != null else "This", what] if press == "" else "Press %s first, then pull on the line." % press)
	UiFeedback.haptic(table._right, "error")


func _edge_under_laser(origin: Vector3, dir: Vector3) -> Dictionary:
	## The part's edge the laser is on, as a picked entity with where the face was hit (`point`, `normal`, world) and its `distance` along the ray, or {}.
	var hit := _copy_ray(origin, dir)
	if hit.is_empty():
		return {}
	var entity := LaserPick.entity_for(table.table_copy, hit, origin)
	if str(entity.get("kind", "")) != "edge":
		return {}
	entity["distance"] = float(hit["distance"])
	entity["point"] = hit["point"]
	entity["normal"] = hit["normal"]
	return entity


func _edge_beats(edge: Dictionary, points: PackedVector3Array, distance: float) -> bool:
	## The nearer along the ray. A line or axis lying on the face that was hit is as deep as the edge: there the one nearer the hit point wins (a tie goes to the line).
	var to_local: Transform3D = table.table_copy.global_transform.affine_inverse()
	var spot: Vector3 = to_local * (edge["point"] as Vector3)
	var normal: Vector3 = (to_local.basis * (edge["normal"] as Vector3)).normalized()
	var on_line := _closest_on(points, spot)
	var at: Vector3 = on_line.get("point", Vector3.INF)
	if on_line.is_empty() or absf((at - spot).dot(normal)) > ON_FACE or absf((on_line["along"] as Vector3).dot(normal)) > 0.001: # (one standing out of the face only meets it)
		return float(edge["distance"]) < distance
	var on_edge := _closest_on(TopologyPick.edge_points(table.table_copy, str(edge["body_id"]), int(edge["index"])), spot)
	return not on_edge.is_empty() and spot.distance_to(on_edge["point"]) < spot.distance_to(at) - ON_FACE


static func _closest_on(points: PackedVector3Array, to: Vector3) -> Dictionary:
	## {point, along (unit)} of the polyline (pairs of segment ends) nearest `to`, or {}.
	var best := {}
	for i in range(0, points.size() - 1, 2):
		var p := Geometry3D.get_closest_point_to_segment(to, points[i], points[i + 1])
		if best.is_empty() or to.distance_to(p) < to.distance_to(best["point"]):
			best = {"point": p, "along": (points[i + 1] - points[i]).normalized()}
	return best


func part_went_on() -> bool:
	## A feature is being changed that others come after: an edge or a corner has another number in the part on the table than in the part that the feature is made on.
	return not editing.is_empty() and not table.build.features.is_empty() and str(table.build.features[-1]["id"]) != str(editing["id"])


func _hover_curves(origin: Vector3, dir: Vector3) -> void:
	_hover_face = {}
	if sketch_picks == null or not is_instance_valid(sketch_picks):
		return
	var hit: Dictionary = sketch_picks.nearest(origin, dir, CURVE_REACH)
	if hit.has("in_3d") and table.active_tool == "loft" and _guide_return == "": # (a section: a line it can not take does not stand in the way of one it can)
		var other: Dictionary = SketchPicks.nearest_of(sketch_picks.candidates().filter(func(c: Dictionary) -> bool: return not c.has("in_3d")), table.table_copy, origin, dir, CURVE_REACH)
		hit = hit if other.is_empty() else other
	var origin_hit := _origin_under_laser(origin, dir) if origin_pick_wanted() else {}
	var for_line: bool = tools.has(table.active_tool) and tools[table.active_tool].takes_line() and not part_went_on()
	var edge_hit := _edge_under_laser(origin, dir) if for_line or picks.edges_offered() else {} # Extrude's direction takes an edge too: the nearest of the three
	if not edge_hit.is_empty(): # it has to beat both
		var beats: bool = hit.is_empty() or _edge_beats(edge_hit, hit["points"], float(hit["distance"]))
		if beats and not origin_hit.is_empty():
			beats = _edge_beats(edge_hit, PackedVector3Array([Vector3.ZERO, ORIGIN_DIRECTIONS[str(origin_hit["item"])] * 100000.0]), float(origin_hit["distance"]))
		if beats:
			hit = edge_hit
			origin_hit = {}
	if not origin_hit.is_empty() and (hit.is_empty() or float(origin_hit["distance"]) <= float(hit["distance"])):
		hovering = _claim(float(origin_hit["distance"])) # (an Origin axis nearer than any sketch line: the line shown is the axis of the part itself)
		highlight.set_hover_entity(table._right, table.table_copy, {})
		if hovering:
			_hover_face = _origin_entity(str(origin_hit["item"]))
			origin_axes.set_hover(str(origin_hit["item"]))
		return
	if hit.is_empty():
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	hovering = _claim(float(hit["distance"]))
	if not hovering:
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	_hover_face = hit
	highlight.set_hover_entity(table._right, table.table_copy, _hover_face)


func _hover_vertices(origin: Vector3, dir: Vector3) -> void:
	## Like the edge hover, but only a corner counts: aim at a face close to the corner (the pick takes the nearer of a corner and an edge within reach).
	## A point of a 3D sketch counts too, unless the part hides it; where both are, the corner is taken.
	var hit := _copy_ray(origin, dir)
	_hover_face = {}
	var found := LaserPick.entity_for(table.table_copy, hit, origin) if not hit.is_empty() and not part_went_on() else {}
	var distance := float(hit.get("distance", INF))
	if str(found.get("kind", "")) != "vertex":
		found = AsPicks3D.nearest_point(_usable_3d(rest_sketches_3d.points), table.table_copy, origin, dir, CURVE_REACH) if rest_sketches_3d != null and is_instance_valid(rest_sketches_3d) else {}
		if found.get("distance", INF) > distance + CURVE_REACH:
			found = {}
		distance = minf(distance, found.get("distance", INF))
	hovering = distance < INF and _claim(distance)
	if not hovering:
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	_hover_face = found
	highlight.set_hover_entity(table._right, table.table_copy, _hover_face)


func _toggle_vertex() -> void:
	if _hover_face.is_empty() or str(_hover_face.get("kind", "")) != "vertex":
		return
	if _hover_face.has("in_3d") and not str(options["pl_method"]) in ["points", "line"]:
		_not_taken_3d("point")
		return
	for i in vertices.size():
		if vertices[i]["key"] == _hover_face["key"]:
			vertices.remove_at(i)
			_refresh_lit()
			_update_options()
			schedule_preview()
			return
	vertices.append(_hover_face.duplicate())
	if vertex_limit > 0 and vertices.size() > vertex_limit:
		vertices.pop_front()
	_refresh_lit()
	table.set_status("%d corner(s) picked." % vertices.size())
	_update_options()
	var feature_tool = tools.get(table.active_tool)
	if feature_tool != null:
		feature_tool.on_pick(self, "vertex")


func vertex_refs() -> Array:
	return vertices.map(func(v): return PartFeatures.vertex_ref(str(v["body_id"]), int(v["index"])))


func _hover_edges(origin: Vector3, dir: Vector3) -> void:
	var hit := _copy_ray(origin, dir)
	_hover_face = {}
	if hit.is_empty():
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	hovering = _claim(float(hit["distance"]))
	if not hovering:
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	var entity := LaserPick.entity_for(table.table_copy, hit, origin)
	_hover_face = entity if str(entity.get("kind", "")) == "edge" else {}
	highlight.set_hover_entity(table._right, table.table_copy, _hover_face)


# --- The trigger ----------------------------------------------------------------------------

func _on_right_pressed(action: String) -> void:
	if action == "by_button" and intent_cancel_drag():
		return # B lets the dragged label or point go back where it was
	if action == "by_button" and table.is_open() and table.drawer != null and table.drawer.shown:
		clear_part_selection() # B closes the drawer, like its X
		return
	if action == "by_button" and table.is_open() and (sketch3d.back() or frame.back()):
		return
	if action == "by_button" and table.is_open() and intent_back():
		return # F4: one step back in the dimension flow
	if action == table.click_action and table.is_open() and not hovering and selection_first and state in ["pick_plane", "idle"] and (not part_selection.is_empty() or not _selected_build.is_empty()) \
			and not table._right.get_meta("ui_hover", false):
		clear_part_selection() # a pull on empty space (no part entity, no UI) lets go of the selection
		return
	if action == table.click_action and table.is_open() and not hovering and not table._right.get_meta("ui_hover", false) and session == null and tools.has(table.active_tool) \
			and state in ["pick_plane", "pick_edges", "pick_vertices", "pick_faces", "pick_bodies"] and not _line_3d_under_laser(table._right.global_position, -table._right.global_transform.basis.z.normalized()).is_empty():
		_not_taken_3d() # (what these take was not under the laser, but a line of a 3D sketch was)
		return
	if action != table.click_action or not hovering or not table.is_open():
		return
	UiFeedback.haptic(table._right, "press")
	match state:
		"pick_plane":
			if selection_first and _hover_plane == "" and not hover_part_entity.is_empty():
				select_part_entity(hover_part_entity) # T6: the pull selects; New sketch on face is a drawer action
			elif selection_first and _hover_plane == "" and hover_part_entity.is_empty() and not _hover_face.is_empty():
				select_part_entity(_hover_face)
			else:
				await _pick_plane()
		"sketch":
			await intent_select()
		"sketch_3d":
			sketch3d.press()
		"fabrication":
			frame.press()
		"pick_edges":
			_toggle_edge()
		"pick_vertices":
			_toggle_vertex()
		"pick_faces":
			_toggle_face()
		"pick_bodies":
			_toggle_body()
		"pick_curves":
			_toggle_curve()
		"pick_sketch":
			_pick_sketch()
		"pick_origin":
			_pick_origin()
		"pick_extrude":
			await picks.pick()


# --- T6: selection with no tool chosen, and the selection drawer -------------------------------------------------------

func select_part_entity(entity: Dictionary) -> void:
	## A pull on a lit face / edge / corner: it joins the selection, or (already in it) leaves. The drawer shows what can be done with the selection.
	if entity.is_empty() or str(entity.get("kind", "")) not in ["face", "edge", "vertex", "body"]:
		return
	_selected_build = {}
	for i in part_selection.size():
		if str(part_selection[i].get("key", "")) == str(entity.get("key", "")):
			part_selection.remove_at(i)
			_sync_part_selection()
			return
	var e: Dictionary = entity.duplicate()
	if str(e["kind"]) == "face":
		e["planar"] = TopologyPick.is_planar_face(table.table_copy, str(e["body_id"]), int(e["index"]))
	part_selection.append(e)
	_sync_part_selection()
	_say_selection()


func set_part_selection(list: Array) -> void:
	## A rung of the breadcrumb was taken: the selection becomes that level (a body, a feature, a sketch), and the drawer's actions change.
	part_selection = list.filter(func(e) -> bool: return str(e.get("kind", "")) in ["face", "edge", "vertex", "body"])
	_selected_build = {}
	for e in list:
		if str(e.get("kind", "")) in ["feature", "sketch"]:
			_selected_build = e
	if _selected_build.has("feature_id") and table.build != null and table.build.index_of(str(_selected_build["feature_id"])) >= 0:
		table.build.select(str(_selected_build["feature_id"]))
		_selected_build["type"] = str(table.build.row(str(_selected_build["feature_id"])).get("type", ""))
		if str(_selected_build["type"]) == "sketch":
			_selected_build["kind"] = "sketch"
			_selected_build["closed"] = bool(rest_sketches.sketches.get(str(_selected_build["feature_id"]), {}).get("closed", false)) if rest_sketches != null and is_instance_valid(rest_sketches) else true
			_selected_build["open_chain"] = bool(rest_sketches.sketches.get(str(_selected_build["feature_id"]), {}).get("open_chain", false)) if rest_sketches != null and is_instance_valid(rest_sketches) else false
			_selected_build["open_wall"] = server_has("extrude.open_wall")
			_selected_build["thin_sweep"] = server_has("sweep.thin")
		_selected_build["name"] = table.build.name_of_feature(str(_selected_build["feature_id"]))
		_selected_build["suppressed"] = false
	_sync_part_selection()


func select_build_row(feature_id: String) -> void:
	## A Build tree row selected on the tree window: the drawer offers what a sketch or a feature can do (selection_actions.gd).
	if not selection_first or table.build == null or table.build.index_of(feature_id) < 0 or session != null or sketch3d.is_open() or frame.is_open():
		return
	part_selection.clear()
	set_part_selection([{"kind": "feature", "feature_id": feature_id}])


func select_body_row(body_id: String) -> void:
	if not selection_first or session != null or state not in ["pick_plane", "idle"]:
		return
	set_part_selection([{"kind": "body", "body_id": body_id, "key": TopologyPick.body_key(body_id)}])


func clear_part_selection() -> void:
	part_selection.clear()
	_selected_build = {}
	if highlight != null and table.table_copy != null:
		highlight.set_set(table.table_copy, [])
	_let_go_of_build_row()
	_sync_part_selection()


func _let_go_of_build_row() -> void:
	## The Build row's faces are no longer lit on the part (its row stays marked in the tree): neither is its see-through picture, if it is hidden.
	if table != null and table.build != null:
		table.build.selection_lit = false
		table.ghost.sync()


func current_selection() -> Array:
	## What the drawer is about: the part entities, or the selected Build row, or (a sketch open) the sketch's own picks.
	if session != null:
		var out: Array = []
		for e in session.selection:
			var named: Dictionary = (e as Dictionary).duplicate()
			named["name"] = session.name_of(str(e["kind"]), str(e["id"])) # F5 (A1): the backend's number, never the id
			out.append(named)
		for a in session.annotations:
			var named_a: Dictionary = (a as Dictionary).duplicate()
			named_a["name"] = session.name_of(str(a["kind"]), str(a["id"]))
			out.append(named_a)
		return out
	if not _selected_build.is_empty():
		return [_selected_build]
	return part_selection


func _drawer_context() -> Dictionary:
	var copy: MeshInstance3D = table.table_copy
	var ids: Array = copy.get_meta("body_ids") if copy != null and copy.has_meta("body_ids") else []
	var feature_names := {}
	if table.build != null:
		for body in ids:
			var fid := SelectionCrumbs.base_feature_id(str(body))
			if not feature_names.has(fid) and table.build.index_of(fid) >= 0:
				feature_names[fid] = table.build.name_of_feature(fid)
	var sketch_name := "Sketch"
	var sketch_feature := ""
	if session != null and session.feature_id != "": # the open sketch's own feature name ("Sketch 2"), not the word "Sketch"
		sketch_feature = session.feature_id
		if table.build != null and table.build.index_of(sketch_feature) >= 0:
			sketch_name = table.build.name_of_feature(sketch_feature)
	return {"body_names": BuildTree.body_names(ids), "feature_names": feature_names, "part_name": table.build.part_name() if table.build != null else "Part",
		"sketch_name": sketch_name, "sketch_feature_id": sketch_feature, "surface_bodies": [], "has_face_extrude": false}


func _sync_part_selection() -> void:
	## The highlight and the drawer follow the selection: lit on the part, the drawer out while something is selected and no tool is running.
	if table == null or table.drawer == null:
		return
	if highlight != null and table.table_copy != null and session == null and _selected_build.is_empty():
		var lone_body: bool = part_selection.size() == 1 and str(part_selection[0].get("kind", "")) == "body" and str(part_selection[0].get("body_id", "")) == table.build.selected_body
		if not lone_body:
			_let_go_of_build_row()
		highlight.set_set(table.table_copy, part_selection) # (a selected Build row keeps the faces build.select() lit)
	var selection := current_selection()
	var tool_running: bool = str(table.active_tool) != "" and session == null
	if selection.is_empty() or tool_running or sketch3d.is_open() or frame.is_open() or not table.is_open() or not selection_first or state in ["opening", "pick_curves", "pick_sketch"]:
		table.drawer.hide_drawer()
		return
	var ctx := _drawer_context()
	var rungs: Array = SelectionCrumbs.chain(selection, ctx)
	var actions: Array = SelectionActions.actions_for(selection, ctx) if session == null else [] # in a sketch the drawer is the breadcrumb and the X only: the Properties panel is the one options panel (F2)
	table.drawer.show_for(rungs, actions)
	if session == null and not part_selection.is_empty():
		var key_entity: Dictionary = part_selection[part_selection.size() - 1]
		var point = _entity_point(key_entity)
		if point != null:
			table.drawer.show_leader(table.to_local(point))


func _entity_point(entity: Dictionary) -> Variant:
	## Roughly where an entity is, in the world, for the leader line: the middle of its face / the part's centre for others (never fatal if unknown).
	if table.table_copy == null:
		return null
	return table.sight.in_view(table.table_copy.global_transform * table.part_box().get_center())


func _say_selection() -> void:
	var rungs: Array = SelectionCrumbs.chain(part_selection, _drawer_context())
	if not rungs.is_empty():
		table.set_status("%s selected: choose what to do in the drawer at the front of the table. A pull on empty space lets go." % str(rungs[0]["text"]))


func on_drawer_action(id: String) -> void:
	if session != null:
		await on_option(id)
		_sync_part_selection()
		return
	await begin_tool(id, current_selection())


func on_drawer_rung(rung: Dictionary) -> void:
	var picked: Array = rung.get("select", [])
	if str(rung.get("level", "")) == "part":
		part_selection.clear()
		_selected_build = {}
		if highlight != null and table.table_copy != null:
			highlight.set_set(table.table_copy, [])
		table.drawer.show_for([{"id": "part", "text": "Part \"%s\"" % (table.build.part_name() if table.build != null else "Part"), "level": "part", "select": []}], SelectionActions.part_actions())
		return
	set_part_selection(picked if not picked.is_empty() else part_selection)


func begin_tool(tool_id: String, seed: Array) -> bool:
	## Choosing an action in the drawer STARTS the existing tool with the selection already picked, so the user can still add or remove picks, then Apply. The ones that
	## are not deck tools (New sketch on face, Edit sketch, the feature verbs, the Part rung) act directly. Returns false for an id nothing handles.
	var edges_seed: Array = seed.filter(func(e) -> bool: return str(e.get("kind", "")) == "edge")
	var faces_seed: Array = seed.filter(func(e) -> bool: return str(e.get("kind", "")) == "face")
	var vertices_seed: Array = seed.filter(func(e) -> bool: return str(e.get("kind", "")) == "vertex")
	var bodies_seed: Array = seed.filter(func(e) -> bool: return str(e.get("kind", "")) == "body")
	match tool_id:
		"sketch_on_face":
			if faces_seed.is_empty():
				return false
			var f: Dictionary = faces_seed[0]
			clear_part_selection()
			await begin_sketch({"face": {"body_id": str(f["body_id"]), "index": int(f["index"])}})
			return true
		"edit_sketch", "edit_feature":
			var id := str(seed[0].get("feature_id", "")) if not seed.is_empty() else ""
			if id == "":
				return false
			table.build.select(id)
			clear_part_selection()
			await table.build.edit_selected()
			return true
		"rollback":
			table.build.select(str(seed[0].get("feature_id", "")))
			await table.build.toggle_rollback_selected()
			return true
		"delete_feature":
			var del_id := str(seed[0].get("feature_id", ""))
			if table.build.selected_id != del_id:
				table.build.select(del_id)
			await table.build.delete_selected() # asks twice, like the Build row's own Delete: the status line says Sure?
			if table.build.index_of(del_id) < 0:
				clear_part_selection()
			else:
				_sync_part_selection()
			return true
		"suppress":
			table.set_status("Suppress is not built in VR yet (the flat app has it). Hide the feature from the Build tree's eye instead.")
			return true
		"return_arena":
			table.return_to_arena()
			return true
		"properties":
			table.props.set_wanted(true)
			return true
		"appearance":
			table.set_status("Appearance on the table is not built yet: use the Appearance tool on the wrist tablet in the arena.")
			return true
	if table.registry.tool_def(tool_id) == null:
		return false
	var sketch_seed: Dictionary = seed[0] if not seed.is_empty() and str(seed[0].get("kind", "")) == "sketch" else {}
	table.manager.activate(tool_id) # the tool's own on_activated starts its picking (and clears older picks)
	if not sketch_seed.is_empty():
		for i in 40:
			if state == "pick_sketch":
				break
			await table.get_tree().process_frame
		var sid := str(sketch_seed.get("feature_id", ""))
		if tool_id == "loft":
			seed_sketches = [sid]
		else:
			seed_sketch = sid
			_seed_tool = tool_id
			if tool_id in ["extrude", "sweep"]:
				picks.read_profile() # not waited for: its profiles and any open line
			if rest_sketches != null and is_instance_valid(rest_sketches):
				highlight.set_set(table.table_copy, rest_sketches.candidates().filter(func(c) -> bool: return str(c["sketch_feature_id"]) == sid))
		_selected_build = {}
		part_selection.clear()
		_update_options()
		schedule_preview()
		return true
	# face edges: Fillet / Chamfer on a face rounds ITS edges
	if tool_id in ["fillet", "chamfer"] and edges_seed.is_empty() and not faces_seed.is_empty():
		edges_seed = _edges_of_faces(faces_seed)
	edges = edges_seed.map(func(e) -> Dictionary: return _entity_copy(e))
	faces = faces_seed.map(func(e) -> Dictionary: return _entity_copy(e))
	vertices = vertices_seed.map(func(e) -> Dictionary: return _entity_copy(e))
	bodies = bodies_seed.map(func(e) -> Dictionary: return _entity_copy(e))
	part_selection.clear()
	_selected_build = {}
	_refresh_lit()
	var feature_tool = tools.get(tool_id)
	if feature_tool != null:
		for kind in ["edge", "face", "vertex", "body"]:
			if (kind == "edge" and not edges.is_empty()) or (kind == "face" and not faces.is_empty()) or (kind == "vertex" and not vertices.is_empty()) or (kind == "body" and not bodies.is_empty()):
				feature_tool.on_pick(self, kind)
	_sync_part_selection()
	_update_options()
	schedule_preview()
	return true


func _entity_copy(e: Dictionary) -> Dictionary:
	var out := e.duplicate()
	out.erase("planar")
	return out


func _edges_of_faces(face_entities: Array) -> Array:
	## The edges of the faces, from the part's topology (mesh_identity.gd's face_edges), each once.
	var out: Array = []
	var seen := {}
	var topo: Dictionary = table.table_copy.get_meta("topology", {}) if table.table_copy != null else {}
	for f in face_entities:
		var body: Dictionary = topo.get(str(f["body_id"]), {})
		var face_edges: Variant = body.get("face_edges", {})
		var list: Array = []
		if face_edges is Dictionary:
			list = face_edges.get(int(f["index"]), face_edges.get(str(f["index"]), []))
		elif face_edges is Array and int(f["index"]) < (face_edges as Array).size():
			list = face_edges[int(f["index"])]
		for idx in list:
			var key: String = TopologyPick.entity_key("edge", str(f["body_id"]), int(idx))
			if not seen.has(key):
				seen[key] = true
				out.append({"kind": "edge", "body_id": str(f["body_id"]), "index": int(idx), "key": key})
	return out


func _pick_plane() -> void:
	var spec := {}
	if _hover_plane.begins_with("plane:"):
		var made: Dictionary = table.build.row(_hover_plane.substr(6))
		spec = {"plane_feature_id": _hover_plane.substr(6), "plane": SketchMath.basis_from_plane_response(made)}
	elif _hover_plane != "":
		spec = {"fixed": _hover_plane}
	elif not _hover_face.is_empty():
		var body := str(_hover_face["body_id"])
		var index := int(_hover_face["index"])
		if not TopologyPick.is_planar_face(table.table_copy, body, index):
			table.set_status("That face isn't flat. Pick a flat face or one of the reference planes.")
			UiFeedback.haptic(table._right, "error")
			return
		spec = {"face": {"body_id": body, "index": index}}
	else:
		return
	var feature_tool = tools.get(table.active_tool)
	if feature_tool != null and feature_tool.wants_plane_pick():
		await feature_tool.on_plane_picked(self, spec)
		return
	await begin_sketch(spec)


func sync_plane_markers() -> void:
	## The planes the user made (Create Plane, or any plane not just sitting on a face a sketch was started on) are drawn with the three reference planes.
	if markers == null or not is_instance_valid(markers) or table == null or table.build == null:
		return
	var wanted := {}
	for row in table.build.features:
		if str(row.get("type", "")) != "create_plane":
			continue
		if str(row.get("plane_type", "")) == "offset_face" and is_zero_approx(float(row.get("offset", 0.0))):
			continue # the plane a sketch on a face made, lying on the face itself
		var basis: Dictionary = SketchMath.basis_from_plane_response(row)
		if not basis.is_empty():
			wanted["plane:%s" % str(row["id"])] = [basis, BuildTree.name_of(table.build.features, str(row["id"]))]
	var stale := false
	for key in markers._custom.keys():
		if not wanted.has(key):
			stale = true
	if stale:
		markers.clear_custom()
	for key in wanted:
		markers.add_plane(key, wanted[key][0], str(wanted[key][1]))
	# At rest (Visibility drawer): the reference planes follow their switch, each made plane its own hide state
	if origin_axes != null and is_instance_valid(origin_axes):
		origin_axes.set_rest(table.build.visibility.is_on(Visibility.ORIGIN_AXES))
		origin_axes.set_user_hidden(table.build.visibility.is_hidden_by_user(Visibility.ORIGIN_AXES))
	markers.set_rest_fixed(table.build.visibility.is_on(Visibility.REFERENCE_PLANES))
	markers.set_fixed_hidden(table.build.visibility.is_hidden_by_user(Visibility.REFERENCE_PLANES))
	for key in markers._custom.keys():
		markers.set_rest_custom(key, not table.build.is_hidden(str(key).trim_prefix("plane:")))
	table.ghost.sync()


# --- A finished sketch as the seed (Extrude with no sketch open) ---------------------------------

func start_sketch_pick() -> void:
	## Extrude (and its kin) was chosen with no sketch open: the visible finished sketches are offered. Their closed shapes are tinted as a cue; the
	## laser prefers a sketch LINE (circle, arc), exactly as plane picking does for the planes.
	if not state in PICK_FROM_STATES or table.table_copy == null or api == null or session != null:
		return
	seed_sketch = ""
	set_state("pick_sketch")
	await sync_rest_sketches()
	if state != "pick_sketch":
		return
	_show_sketch_pick()


func _show_sketch_pick() -> void:
	if rest_sketches != null and is_instance_valid(rest_sketches):
		rest_sketches.set_tint(true)
	if seed_sketch == "":
		table.set_status(_sketch_pick_hint())
	_update_options()


func _method_hint() -> String:
	## What to tap for the circle / rectangle / line way just chosen.
	match [session.tool, session.circle_method if session.tool == "circle" else (session.rect_method if session.tool == "rectangle" else session.line_method)]:
		["circle", "three"]:
			return "Pick three points on the circle."
		["circle", "centre"]:
			return "Pick the centre, then a point on the circle."
		["rectangle", "centre"]:
			return "Pick the centre, then a corner."
		["rectangle", "three"]:
			return "Pick the two ends of one side, then a point for the width."
		["rectangle", "corners"]:
			return "Pick two opposite corners."
		["line", "middle"]:
			return "Pick the middle of the line, then one end."
		["line", "ends"]:
			return "Point at the sheet and pull the trigger to place the start, then the end."
	return ""


func _sketch_pick_hint() -> String:
	var any_sketch := false
	for row in table.build.features:
		if str(row.get("type", "")) == "sketch":
			any_sketch = true
	if not any_sketch:
		return "Draw a closed shape on a plane first."
	var visible_count := 0
	if rest_sketches != null and is_instance_valid(rest_sketches):
		for id in rest_sketches.sketches:
			if bool(rest_sketches.sketches[id]["included"]):
				visible_count += 1
	if visible_count == 0:
		return "No sketches are visible. Show them in Visibility (the Sketches tile)."
	return "Aim at a line of a sketch and pull the trigger to use it (%d visible)." % visible_count


func _end_sketch_pick(new_state := "") -> void:
	if not (new_state in ["pick_curves", "pick_bodies", "pick_extrude"] and (seed_sketch != "" or not seed_sketches.is_empty())): # Sweep keeps its profile while the path is picked, and any seed tool while the targets are
		seed_sketch = ""
		seed_sketches.clear()
		if session == null:
			revolve_axis = ""
			revolve_axis_sketch = ""
	if rest_sketches != null and is_instance_valid(rest_sketches):
		rest_sketches.set_tint(false)
	if highlight != null and is_instance_valid(highlight) and table.table_copy != null:
		highlight.set_set(table.table_copy, [])
		highlight.set_hover_entity(table._right, table.table_copy, {})


func _hover_sketch_pick(origin: Vector3, dir: Vector3) -> void:
	_hover_face = {}
	var hit: Dictionary = rest_sketches.nearest(origin, dir, CURVE_REACH) if rest_sketches != null and is_instance_valid(rest_sketches) else {} # only the sketches the Visibility model shows are candidates
	var hit_3d := _line_3d_under_laser(origin, dir)
	if not hit_3d.is_empty() and (hit.is_empty() or _takes_3d_axis() and float(hit_3d["gap"]) < float(hit["gap"])): # (a line that can not be taken does not stand in the way)
		hit = hit_3d
	var origin_hit := _origin_under_laser(origin, dir) if origin_pick_wanted() else {}
	if not origin_hit.is_empty() and (hit.is_empty() or float(origin_hit["distance"]) <= float(hit["distance"])):
		hovering = _claim(float(origin_hit["distance"])) # (Revolve's axis: an Origin axis nearer than any sketch line)
		highlight.set_hover_entity(table._right, table.table_copy, {})
		if hovering:
			_hover_face = {"kind": "origin", "origin_axis": str(origin_hit["item"]), "key": "origin:%s" % str(origin_hit["item"])}
			origin_axes.set_hover(str(origin_hit["item"]))
		return
	if hit.is_empty():
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	hovering = _claim(float(hit["distance"]))
	if not hovering:
		highlight.set_hover_entity(table._right, table.table_copy, {})
		return
	_hover_face = hit
	highlight.set_hover_entity(table._right, table.table_copy, _hover_face)


func _takes_3d_axis() -> bool:
	## While a sketch is picked in the viewport, a line of a 3D sketch can only be the axis of a Revolve that has its sketch.
	return table.active_tool == "revolve" and seed_sketch != ""


func _pick_sketch() -> void:
	## The trigger on a sketch line: that sketch is the seed (again: let it go). A sketch with no closed shape is refused with a reason.
	if str(_hover_face.get("kind", "")) == "origin" and table.active_tool == "revolve" and seed_sketch != "":
		_pick_origin_axis() # O5b: Revolve about an Origin axis
		return
	if not editing.is_empty():
		return # an edited feature keeps the sketch it was made from (and the profiles picked in it)
	if _hover_face.has("in_3d") and not _takes_3d_axis():
		_not_taken_3d() # (a 3D sketch has no profile; its lines can be Revolve's axis)
		return
	if _hover_face.is_empty() or str(_hover_face.get("kind", "")) != "curve" or rest_sketches == null or not is_instance_valid(rest_sketches):
		return
	var id := str(_hover_face["sketch_feature_id"])
	var name: String = table.build.name_of_feature(id)
	if table.active_tool == "loft":
		_toggle_section(id, name)
		return
	if table.active_tool == "revolve" and seed_sketch != "":
		_pick_axis() # Revolve: the first sketch is the profile; after that a pull on any visible sketch's line is the axis
		return
	if seed_sketch == id:
		seed_sketch = ""
		highlight.set_set(table.table_copy, [])
		table.set_status(_sketch_pick_hint())
	elif not bool(rest_sketches.sketches.get(id, {}).get("closed", false)) and not (_open_chain_usable() and bool(rest_sketches.sketches.get(id, {}).get("open_chain", false))):
		table.set_status("%s has no closed shape to use." % ("%s (a thin revolve can use one open line chain)" % name if table.active_tool == "revolve" else name))
		UiFeedback.haptic(table._right, "error")
		return
	else:
		seed_sketch = id
		options.erase("ext_profiles")
		options.erase("sw_profiles")
		if table.active_tool in ["extrude", "sweep"]:
			picks.read_profile() # not waited for
		_seed_tool = str(table.active_tool)
		revolve_axis = ""
		revolve_axis_sketch = ""
		highlight.set_set(table.table_copy, rest_sketches.candidates().filter(func(c): return str(c["sketch_feature_id"]) == id))
		if table.active_tool == "revolve":
			table.set_status("%s: closed shape ready. Now pull the trigger on a line of it to spin it about." % name)
		elif table.active_tool == "sweep":
			table.set_status("%s is the profile. Now aim at a line of an earlier sketch and pull the trigger for the path." % name)
			set_pick_mode("curves") # the path is picked as lines of OTHER sketches, as before; the profile stays
			_update_options()
			return
		else:
			var open := not bool(rest_sketches.sketches.get(id, {}).get("closed", false))
			table.set_status("%s: %s ready. Set the values, then Apply." % [name, "open line (a thin wall)" if open else "closed shape"])
	_update_options()
	schedule_preview()


func _toggle_section(id: String, name: String) -> void:
	## Loft with no sketch open: each pull on a sketch adds it as the next section (in pick order), another pull on it takes it out.
	if seed_sketches.has(id):
		seed_sketches.erase(id)
	elif not bool(rest_sketches.sketches.get(id, {}).get("closed", false)):
		table.set_status("%s has no closed shape to use." % name)
		UiFeedback.haptic(table._right, "error")
		return
	else:
		seed_sketches.append(id)
		_seed_tool = "loft"
	highlight.set_set(table.table_copy, rest_sketches.candidates().filter(func(c): return seed_sketches.has(str(c["sketch_feature_id"]))))
	table.set_status("%d section(s) picked. Pull on another sketch to add it (two or more), then Apply." % seed_sketches.size() if not seed_sketches.is_empty() else _sketch_pick_hint())
	_update_options()
	schedule_preview()


func _pick_axis() -> void:
	## Revolve with a picked profile: the hovered line (of ANY visible sketch, the profile's or another) is the axis, the same line again lets it go.
	## A circle or arc cannot be one. (The reference axes X, Y, Z are not offered: the backend takes a sketch line only.)
	if str(_hover_face.get("entity_type", "")) != "line":
		table.set_status("The axis has to be a straight line of a sketch.")
		UiFeedback.haptic(table._right, "error")
		return
	var in_3d: bool = _hover_face.has("in_3d")
	var line: String = PartFeatures.axis_3d(_hover_face["sketch_feature_id"], _hover_face["entity_id"]) if in_3d else str(_hover_face["entity_id"])
	var line_sketch := str(_hover_face["sketch_id"])
	if in_3d and revolve_axis != line and not AsPicks3D.in_plane(_hover_face, rest_sketches.sketches.get(seed_sketch, {}).get("plane", {})):
		table.set_status("The axis must lie in the plane of the sketch. Pick another one.")
		UiFeedback.haptic(table._right, "error")
		return
	if origin_axes != null and is_instance_valid(origin_axes):
		origin_axes.set_chosen([]) # (a sketch line replaces an Origin axis, or lets go of nothing)
	if revolve_axis == line and (in_3d or seed_axis_sketch_id() == line_sketch):
		revolve_axis = ""
		revolve_axis_sketch = ""
	else:
		revolve_axis = line
		revolve_axis_sketch = line_sketch
	var lit: Array = rest_sketches.candidates().filter(func(c): return str(c["sketch_feature_id"]) == seed_sketch)
	if revolve_axis != "":
		lit.append(_hover_face.duplicate())
	highlight.set_set(table.table_copy, lit)
	table.set_status("Axis set. Set the angle, then Apply." if revolve_axis != "" else "Axis let go. Pull the trigger on a line of a sketch to spin it about.")
	_update_options()
	schedule_preview()


func _pick_origin_axis() -> void:
	## O5b: Revolve's axis is an Origin axis of the part (X, Y or Z), picked in 3D; the same axis again lets it go. It must lie in the profile's sketch plane (the backend refuses one that
	## does not: `invalid_axis_ref`, `axis_not_in_sketch_plane`), which is said here when the plane is known, so nothing is sent for an axis that cannot be.
	var item := str(_hover_face["origin_axis"])
	var wanted := ORIGIN_AXIS_PREFIX + item
	if revolve_axis == wanted:
		revolve_axis = ""
		revolve_axis_sketch = ""
	else:
		var plane: Dictionary = rest_sketches.sketches.get(seed_sketch, {}).get("plane", {}) if rest_sketches != null and is_instance_valid(rest_sketches) else {}
		if not plane.is_empty() and not SketchMath.axis_in_plane(item, plane):
			table.set_status("The %s axis is not in that sketch's plane: a revolve axis has to lie in it. Pick a line of the sketch or an axis the plane contains." % item.to_upper())
			UiFeedback.haptic(table._right, "error")
			return
		revolve_axis = wanted
		revolve_axis_sketch = ""
	var lit: Array = rest_sketches.candidates().filter(func(c): return str(c["sketch_feature_id"]) == seed_sketch)
	highlight.set_set(table.table_copy, lit)
	if origin_axes != null and is_instance_valid(origin_axes):
		origin_axes.set_chosen([revolve_axis.trim_prefix(ORIGIN_AXIS_PREFIX)] if revolve_axis.begins_with(ORIGIN_AXIS_PREFIX) else [])
	table.set_status("Axis set (the %s axis). Set the angle, then Apply." % item.to_upper() if revolve_axis != "" else "Axis let go. Pull the trigger on a line of a sketch, or an axis of the Origin, to spin it about.")
	_update_options()
	schedule_preview()


func seed_axis_sketch_id() -> String:
	## The own id of the sketch the axis line is in: the one it was picked from, else the profile's.
	return revolve_axis_sketch if revolve_axis_sketch != "" else seed_sketch_internal_id()


func clear_seed() -> void:
	## Revolve's Clear: forget the profile and the axis and offer the sketches again.
	seed_sketch = ""
	revolve_axis = ""
	revolve_axis_sketch = ""
	if highlight != null and table.table_copy != null:
		highlight.set_set(table.table_copy, [])
	table.set_status(_sketch_pick_hint())
	_update_options()
	schedule_preview()


func _open_chain_usable() -> bool:
	## Can the active tool make something of a sketch with no closed shape but one open line chain?
	return table.active_tool == "revolve" or (table.active_tool == "extrude" and server_has("extrude.open_wall")) or (table.active_tool == "sweep" and server_has("sweep.thin"))


func seed_sketch_internal_id() -> String:
	## The sketch's own id (what an axis reference and the sketch routes name), as opposed to its feature id.
	if session != null:
		return session.sketch_id
	if rest_sketches != null and is_instance_valid(rest_sketches):
		return str(rest_sketches.sketches.get(seed_sketch, {}).get("sketch_id", ""))
	return ""


func seed_sketch_id() -> String:
	## The sketch a seed tool works on: the open sketch, else the finished one picked in the viewport.
	return session.feature_id if session != null else seed_sketch


func seed_ready() -> bool:
	## The seed is a sketch with a closed shape an extrude can use.
	if session != null:
		return session.profile_ok()
	return seed_sketch != "" and rest_sketches != null and is_instance_valid(rest_sketches) and bool(rest_sketches.sketches.get(seed_sketch, {}).get("closed", false))


func seed_open_chain() -> bool:
	## The seed sketch has no closed shape but one open chain of lines / arcs: only a thin Revolve, Extrude or Sweep can use it.
	if not editing.is_empty():
		return bool(picks.current().get("open_chain", false))
	if session != null:
		return session.open_chain_ok()
	return seed_sketch != "" and rest_sketches != null and is_instance_valid(rest_sketches) and not bool(rest_sketches.sketches.get(seed_sketch, {}).get("closed", false)) and bool(rest_sketches.sketches.get(seed_sketch, {}).get("open_chain", false))


func seed_tool_active() -> bool:
	return str(table.active_tool) in ["extrude", "revolve", "sweep", "loft"]


func targets_option() -> Dictionary:
	## The Targets button of a tool working on a picked sketch: the bodies a boss fuses into (a cut cuts), picked with the laser.
	var n := bodies.size()
	return {"id": "targets", "text": "Targets: %s" % ("pick..." if state == "pick_bodies" and n == 0 else ("none" if n == 0 else "%d picked" % n)), "toggle": true, "pressed": state == "pick_bodies"}


func toggle_target_picking() -> void:
	## Targets pressed: the laser picks bodies (none, one or many; pull again to let one go); pressed again it goes back to what it was picking.
	if state == "pick_extrude":
		await picks.end() # one pick at a time
	if state == "pick_bodies" and _targets_return != "":
		var back := _targets_return
		_targets_return = ""
		set_state(back)
		if back == "pick_curves":
			await set_pick_mode("curves") # Sweep's path lines are read again
		elif back == "pick_sketch":
			_show_sketch_pick()
			_relight_seed()
		_update_options()
		return
	if not state in ["pick_sketch", "pick_curves"] or session != null:
		return
	_targets_return = state
	body_limit = 0
	set_state("pick_bodies")
	_refresh_lit()
	table.set_status("Aim at the bodies to fuse into (or cut) and pull the trigger; none is a new body. Press Targets again when done.")
	_update_options()


# --- Loft guides ---------------------------------------------------------------------------------

func guide_option_rows() -> Array:
	## The Loft panel's guide rows: one "Guide N (k curves) x" per finished guide, then Add guide, or Done / Cancel guide while one is being picked.
	var rows: Array = []
	for i in guides.size():
		rows.append({"id": "guide_del_%d" % i, "text": "Remove guide %d (%d curve%s)" % [i + 1, (guides[i] as Array).size(), "" if (guides[i] as Array).size() == 1 else "s"], "disabled": _guide_return != ""})
	if _guide_return != "":
		var there := guide_draft.size() - _guide_gone()
		rows.append({"id": "guide_done", "text": "Done: guide %d (%d curve%s)" % [(_guide_at if _guide_at >= 0 else guides.size()) + 1, there, "" if there == 1 else "s"], "disabled": guide_draft.is_empty() or _guide_gone() > 0})
		rows.append({"id": "guide_cancel", "text": "Cancel guide"})
	else:
		rows.append({"id": "guide_add", "text": "Mend guide" if guides.any(func(g: Array) -> bool: return g.any(_is_gone)) else "Add guide"})
	return rows


func is_picking_guide() -> bool:
	return _guide_return != ""


func start_guide_pick() -> void:
	## Add guide pressed: the laser picks the curves of the guide, each pull adds one to the chain (pull again to take it out); Done keeps it. The picked
	## sections stay as they are. Needs the finished sketches' curves, so the editor moves to curve picking (and back when the guide is done).
	if _guide_return != "" or session != null or not state in ["pick_sketch", "pick_curves"]:
		return
	_guide_return = state
	_guide_at = guides.find_custom(func(g: Array) -> bool: return g.any(_is_gone)) # (a guide with a line that is gone is mended first)
	guide_draft = [] if _guide_at < 0 else guides[_guide_at].duplicate()
	if state != "pick_curves":
		set_state("pick_curves") # from pick_sketch: the picked sections stay (the seed is kept for a curve pick)
		await _load_sketch_picks()
	table.set_status("Aim at the curves of the guide in order and pull the trigger on each, then press Done. It has to touch every section." if _guide_at < 0
			else "Pull on the line to use in place of the one that is gone, then press Done.")
	_refresh_lit()
	_update_options()


func _guide_gone() -> int:
	## How many lines of the guide being picked are not in their 3D sketch any more, and have no other in their place yet.
	return guide_draft.filter(_is_gone).size()


func _guide_text() -> String:
	var gone := _guide_gone()
	return "%d curve(s) in the guide. %s" % [guide_draft.size() - gone, "Press Done when it is complete." if gone == 0 else "%d more to replace." % gone]


func _toggle_guide_curve() -> void:
	for i in guide_draft.size():
		if guide_draft[i]["key"] == _hover_face["key"]:
			guide_draft.remove_at(i)
			_refresh_lit()
			table.set_status(_guide_text())
			_update_options()
			return
	var gone := guide_draft.find_custom(_is_gone)
	if gone >= 0:
		guide_draft[gone] = _hover_face.duplicate()
	else:
		guide_draft.append(_hover_face.duplicate())
	_refresh_lit()
	table.set_status(_guide_text())
	_update_options()


func finish_guide_pick(keep: bool) -> void:
	## Done (keep) or Cancel guide: back to what was being picked.
	if _guide_return == "":
		return
	if keep and _guide_gone() > 0:
		table.set_status(_guide_text())
		return
	var back := _guide_return
	_guide_return = ""
	if keep and not guide_draft.is_empty():
		if _guide_at < 0:
			guides.append(guide_draft)
		else:
			guides[_guide_at] = guide_draft
	guide_draft = []
	_guide_at = -1
	if back == "pick_sketch":
		set_state("pick_sketch")
		_show_sketch_pick()
		_relight_seed()
	else:
		_refresh_lit()
	_update_options()
	if keep:
		schedule_preview()


func remove_guide(index: int) -> void:
	if index < 0 or index >= guides.size() or _guide_return != "":
		return
	guides.remove_at(index)
	_refresh_lit()
	_update_options()
	schedule_preview()


func guide_refs() -> Array:
	## The finished guides as the backend's refs: an Array (one per guide) of Arrays of {sketch_id, entity_type, entity_id} or, for a line of a 3D sketch, its own.
	return guides.map(func(g): return curve_refs_of(g))


func _relight_seed() -> void:
	if rest_sketches == null or not is_instance_valid(rest_sketches):
		return
	var ids: Array = seed_sketches.duplicate()
	if seed_sketch != "":
		ids.append(seed_sketch)
	highlight.set_set(table.table_copy, rest_sketches.candidates().filter(func(c): return ids.has(str(c["sketch_feature_id"]))) + _held_lines())


func has_drawn() -> bool:
	## Whether a sketch of the part, 2D or 3D, open or closed, has something in it. One that has not been read yet counts.
	if session != null and session.has_drawn() or sketch3d.is_open() and not sketch3d.session.drawing.state.is_empty():
		return true
	var read: bool = rest_sketches != null and is_instance_valid(rest_sketches) and _rest_read == _rest_signature and _rest_read.begins_with("%s|%d|" % [part_id, _rest_version])
	for row in table.build.features:
		var id := str(row["id"])
		if row.get("type") == "sketch" and (session == null or id != session.feature_id):
			if not read or not rest_sketches.sketches.get(id, {}).get("empty", false):
				return true
		elif row.get("type") == TableSketch3D.TYPE and not (sketch3d.is_open() and id == sketch3d.session.feature_id) and row.get("state") is Dictionary:
			if not TableSketch3D.State.from_json(row["state"]).is_empty():
				return true
	return false


func work_key() -> Array:
	## Changes with everything that is done to the part: the same twice means that nothing was done in between.
	return [part_id, _rest_version, state, table.active_tool, feature_stack.duplicate(), redo_stack.size(), table.build.features.map(func(f: Dictionary) -> String: return str(f["id"])),
			[session.feature_id, session.revision] if session != null else [],
			[sketch3d.session.drawing.state, sketch3d.session.drawing.base()] if sketch3d.is_open() else [], [frame.run, frame.run.steps] if frame.is_open() else []]


func sync_rest_sketches() -> void:
	## The finished sketches the Visibility model shows are drawn on the table's copy at rest (lines, circles and arcs, as plane picking
	## and curve picking draw them). They are read from the backend when the part's sketches change (a signature of the sketch rows plus a
	## version bumped when the part is rebuilt or a sketch is left); hiding and showing one only redraws. Not drawn while a sketch is open
	## (the sheet is the drawing) or while curves are being picked (sketch_picks draws them then).
	if table == null or table.build == null or table.table_copy == null or part_id == "" or api == null or not api.is_configured():
		return
	_sync_rest_sketches_3d()
	var ids: Array = []
	for row in table.build.features:
		if str(row.get("type", "")) == "sketch" and str(row.get("sketch_id", "")) != "":
			ids.append(str(row["id"]))
	var signature := "%s|%d|%s" % [part_id, _rest_version, ",".join(ids)]
	var copy: MeshInstance3D = table.table_copy
	if signature != _rest_signature or rest_sketches == null or not is_instance_valid(rest_sketches) or rest_sketches.get_parent() != copy:
		if ids.is_empty():
			if rest_sketches != null and is_instance_valid(rest_sketches):
				rest_sketches.queue_free()
			rest_sketches = null
			_rest_signature = signature
			return
		_rest_signature = signature
		_rest_token += 1
		var mine := _rest_token
		var fresh: Node3D = SketchPicks.new()
		fresh.name = "RestSketches"
		fresh.visible = false
		copy.add_child(fresh)
		await fresh.load_sketches(Callable(self, "_call"), part_id, table.build.features, Callable(self, "_plane_for_row"))
		if mine != _rest_token or table.table_copy != copy or not is_instance_valid(fresh):
			if is_instance_valid(fresh):
				fresh.queue_free()
			return
		if rest_sketches != null and is_instance_valid(rest_sketches):
			rest_sketches.queue_free()
		rest_sketches = fresh
		_rest_read = signature
	rest_sketches.apply_hidden(table.build.hidden_ids() + frame.left_out())
	rest_sketches.visible = not (state in ["sketch", "pick_curves"])
	table.ghost.sync() # (a hidden sketch that is selected: its curves may only have been read now)
	if state == "pick_sketch":
		if seed_sketch != "" and not bool(rest_sketches.sketches.get(seed_sketch, {}).get("included", false)):
			seed_sketch = "" # the picked sketch was hidden (or is gone): it is no longer a seed
			highlight.set_set(table.table_copy, [])
			schedule_preview()
		var kept: Array = seed_sketches.filter(func(id): return bool(rest_sketches.sketches.get(id, {}).get("included", false)))
		if kept.size() != seed_sketches.size():
			seed_sketches = kept
			highlight.set_set(table.table_copy, rest_sketches.candidates().filter(func(c): return seed_sketches.has(str(c["sketch_feature_id"]))))
			schedule_preview()
		_show_sketch_pick()


func _sync_rest_sketches_3d() -> void:
	## The closed 3D sketches: their rows have the whole sketch in them, so nothing is read for it.
	if rest_sketches_3d == null or not is_instance_valid(rest_sketches_3d) or rest_sketches_3d.get_parent() != table.table_copy:
		rest_sketches_3d = AtRest3D.new()
		table.table_copy.add_child(rest_sketches_3d)
	rest_sketches_3d.show_rows(table.build.features, table.build.hidden_ids() + left_out(), sketch3d.session.feature_id if sketch3d.is_open() else "")
	rest_sketches_3d.visible = not (state in ["sketch", "pick_curves"])


func sketch_3d_blocks(then: String) -> bool:
	## A 3D sketch or a frame is open, and only one is at a time: says so.
	if sketch3d.is_open():
		table.set_status("A 3D sketch is open. Press Exit sketch first, then %s." % then)
	elif frame.is_open():
		table.set_status("A frame is open. Press Done first, then %s." % then)
	return sketch3d.is_open() or frame.is_open()


func left_out() -> Array:
	## The features the table's copy is drawn without: those that are rolled back, and while a frame is open that one and what comes after it.
	var out: Array = table.build.rollback_excluded()
	return out + frame.left_out().filter(func(id: String) -> bool: return not out.has(id))


func mirror_across(spec: Dictionary) -> bool:
	## The Mirror tool's pull: reflects every body of the part across the picked reference plane ({"fixed": "XY"}) or flat face
	## ({"face": {body_id, index}}). One feature, taken back by Undo like the others.
	if api == null or table.table_copy == null:
		return false
	if table.build.is_rolled_back_any():
		table.set_status("The part is rolled back. Roll forward in the Build tree before adding to it.")
		UiFeedback.haptic(table._right, "error")
		return false
	table.set_status("Mirroring...")
	var mirror_request: Dictionary = tools["mirror"].request(self, {"spec": spec})
	var result: Dictionary = await features.post(part_id, mirror_request)
	if not result["ok"]:
		table.set_status("Couldn't mirror it: %s" % str(result["error"]))
		UiFeedback.haptic(table._right, "error")
		return false
	feature_stack.append(str(result["id"]))
	created_requests[str(result["id"])] = {"type": "mirror", "route": mirror_request["route"], "body": mirror_request["body"]}
	redo_stack.clear()
	var refreshed: bool = await refresh_geometry()
	UiFeedback.haptic(table._right, "confirm")
	table.set_status("Mirrored." if refreshed else "Mirrored, but the new shape couldn't be fetched.")
	table.notify_edited(part_id, _edited_nodes)
	_update_options()
	return true


func begin_sketch(spec: Dictionary) -> bool:
	## Opens a sketch on a reference plane ({"fixed": "XY"}) or a flat face ({"face": {body_id, index}}) of the part on
	## the table: turns the part to lay the plane flat, and shows the sheet. False if the backend refused.
	if state == "opening" or table.table_copy == null or sketch_3d_blocks("New sketch"):
		return false
	if spec.has("face"):
		chosen_face = {"body_id": str(spec["face"]["body_id"]), "index": int(spec["face"]["index"])}
		chosen_plane = ""
	elif spec.has("fixed"):
		chosen_plane = str(spec["fixed"])
		chosen_face = {}
	elif spec.has("plane_feature_id"):
		chosen_plane = "plane:%s" % str(spec["plane_feature_id"])
		chosen_face = {}
	set_state("opening")
	table.set_status("Opening a sketch...")
	var new_session := SketchSession.new(Callable(self, "_call"))
	new_session.owner_part_id = part_id
	new_session.status.connect(func(text: String) -> void: table.set_status(text))
	var ok: bool = await new_session.open_sketch(spec)
	if not ok or table.table_copy == null:
		chosen_face = {}
		chosen_plane = ""
		if state == "opening":
			set_state("pick_plane")
		return false
	session = new_session
	_sync_text_settings()
	_opened_revision = session.revision
	session.changed.connect(_on_session_changed)
	session.fully_constrained.connect(_on_fully_constrained)
	_light_chosen_plane()
	_build_view()
	table.orient_to_plane(session.plane)
	set_state("sketch")
	_sync_deck()
	if SKETCH_TOOLS.has(table.active_tool) or CONSTRAIN_TOOLS.has(table.active_tool) or table.active_tool in ["dimension", SELECT_TOOL, "revolve"] or EDIT_TOOLS.has(table.active_tool):
		session.set_tool(table.active_tool)
	elif table.active_tool == "":
		table.manager.activate(SELECT_TOOL) # a sketch opens ready to pick things; choose a drawing tool to draw
	table.set_status(_sketch_hint())
	return true


func reopen_sketch(feature_id: String) -> bool:
	## Opens a sketch the part already has, from its row in the Build tree: reads its entities, turns the part to stand its plane up like a
	## new sketch, and carries on in Select. Editing it changes the part as soon as Done is pressed (anything built on the sketch follows).
	if state == "opening" or table.table_copy == null or part_id == "" or session != null or sketch_3d_blocks("open another"):
		if session != null:
			table.set_status("Finish the open sketch first (Done), then open another.")
		return false
	var row: Dictionary = table.build.row(feature_id)
	if row.is_empty() or str(row.get("type", "")) != "sketch" or str(row.get("sketch_id", "")) == "":
		return false
	set_state("opening")
	table.set_status("Opening the sketch...")
	var described: Dictionary = await _call(HTTPClient.METHOD_GET, "/sketch/sketches/%s" % str(row["sketch_id"]), null)
	if not described["ok"] or not (described["json"] is Dictionary):
		set_state("pick_plane")
		table.set_status("Couldn't read that sketch: %s" % str(described["error"]))
		return false
	var info: Dictionary = described["json"]
	var plane: Dictionary = {}
	chosen_plane = ""
	chosen_face = {}
	if info.get("plane") is String:
		plane = SketchMath.fixed_basis(str(info["plane"]))
		chosen_plane = str(info["plane"])
	elif row.get("plane_feature_id") != null:
		var plane_row: Dictionary = table.build.row(str(row["plane_feature_id"]))
		plane = SketchMath.basis_from_plane_response(plane_row)
		var refs: Array = plane_row.get("face_refs", [])
		if not refs.is_empty() and refs[0] is Dictionary:
			var ref: Dictionary = (refs[0] as Dictionary).get("face_ref", refs[0])
			chosen_face = {"body_id": str(ref.get("body_id", "")), "index": int(ref.get("index", 0))}
	# The backend's resolved frame (anchor plane -> alignment -> flip / turns -> origin) when the row has one; else the plane with its origin moved
	# (an older backend), which cannot place a flipped or turned sketch, so that one is refused.
	var framed := SketchMath.has_frame(row)
	plane = SketchMath.with_frame(plane, row)
	if plane.is_empty() or (not framed and (bool(info.get("flip", false)) or int(info.get("rotation_quarter_turns", 0)) != 0)):
		chosen_plane = ""
		chosen_face = {}
		set_state("pick_plane")
		table.set_status("That sketch's frame can't be worked out here.")
		return false
	var new_session := SketchSession.new(Callable(self, "_call"))
	new_session.owner_part_id = part_id
	new_session.status.connect(func(text: String) -> void: table.set_status(text))
	var ok: bool = await new_session.reopen(row, plane)
	if not ok or table.table_copy == null:
		chosen_plane = ""
		chosen_face = {}
		if state == "opening":
			set_state("pick_plane")
		return false
	session = new_session
	_sync_text_settings()
	_opened_revision = session.revision
	session.changed.connect(_on_session_changed)
	session.fully_constrained.connect(_on_fully_constrained)
	_light_chosen_plane()
	_build_view()
	table.orient_to_plane(session.plane)
	set_state("sketch")
	_sync_deck()
	table.manager.activate(SELECT_TOOL)
	table.set_status("Sketch open. Select things to change them, draw more, then press Exit sketch.")
	return true


func new_sketch() -> void:
	## The deck's New sketch: an entry, never an exit. Puts the active tool away and asks for the plane or flat face the
	## sketch goes on. With a sketch already open it does nothing but say so: leaving one is Exit sketch's job.
	if table.table_copy == null:
		table.set_status("Put a part on the table first: carry one over it and let go, or pick one in the tree.")
		return
	if state == "opening" or sketch_3d_blocks("New sketch"):
		return
	if session != null:
		table.set_status("A sketch is open. Press Exit sketch first, then New sketch.")
		return
	if table.active_tool != "":
		table.manager.deactivate()
	if state != "pick_plane":
		set_state("pick_plane")
	if markers != null:
		markers.set_markers_visible(true)
	_say_pick_plane()


func finish_sketch() -> void:
	## The deck's Done: leaves the open sketch. If it was changed the part is rebuilt (everything built on the sketch follows) and its
	## mates are flagged like any edit; an untouched sketch just closes.
	if sketch3d.is_open():
		await sketch3d.exit()
		return
	if session == null:
		return
	var changed_it := sketch_is_changed()
	if table.active_tool != "":
		table.manager.deactivate()
	end_sketch()
	if not changed_it or api == null:
		return
	table._main.mark_dirty()
	table.set_status("Rebuilding the part...")
	var refreshed: bool = await refresh_geometry()
	if refreshed:
		table.notify_edited(part_id, _edited_nodes)
		table.set_status("Sketch updated; the part is rebuilt.")
	else:
		table.set_status("The sketch changed, but the part couldn't be rebuilt from it. Undo or fix the sketch, then press Exit sketch again.")


func _light_chosen_plane() -> void:
	## "The chosen plane is highlighted on the part in the table space."
	highlight.set_hover_entity(table._right, table.table_copy, {})
	if not chosen_face.is_empty():
		highlight.set_picks([{"part": table.table_copy, "kind": "face", "body_id": chosen_face["body_id"], "index": chosen_face["index"],
			"face_index": -1, "key": TopologyPick.entity_key("face", str(chosen_face["body_id"]), int(chosen_face["index"]))}])
	else:
		highlight.set_picks([])
	if markers != null:
		markers.set_chosen(chosen_plane)
		markers.set_hover("")


func _build_view() -> void:
	if view != null and is_instance_valid(view):
		view.queue_free()
	var copy: MeshInstance3D = table.table_copy
	var aabb: AABB = table.part_box()
	var plane: Dictionary = session.plane
	var centre := SketchMath.to_sheet(aabb.get_center(), plane)
	view = SketchView.new()
	view.name = "SketchView"
	view.set_meta(SketchClip.OWN, true)
	copy.add_child(view)
	view.setup(plane, table.sheet_window_m, centre, table.effective_scale(), table.tokens)
	view.input_source = input_source
	clip.begin(copy, table._main.view_modes)
	_follow_window()
	_canvas_stale = false
	_sheet_vertices.clear()
	part_refs = null
	session.references_ok = false
	view.set_references(null)
	if markers != null:
		markers.set_markers_visible(false)
	_refresh_view()
	_load_references() # a coroutine, not waited for: with nothing hidden or rolled back it finishes right here


func _load_references() -> void:
	## The part's own corners, edges and holes as references for the sketch that is open. They have to be the geometry the BACKEND resolves this sketch's
	## references against: the part as it stood at the sketch's place in the history (every feature built after it left out). That is the part the table
	## shows when nothing is hidden or rolled back and the sketch is the last thing built, and then the copy's own topology is used at once. Otherwise
	## (something hidden or rolled back, or a reopened sketch with features after it) the part is fetched again the way the Build tree does it, with
	## `rollback_excluded_feature_ids` for what came after the sketch, and only its topology is used; the picture on the table is not changed.
	var my_session = session
	var copy: MeshInstance3D = table.table_copy
	var plane: Dictionary = session.plane
	var excluded := _reference_excluded_ids()
	var topology: Dictionary = {}
	if excluded.is_empty() and not view_is_filtered():
		if copy.has_meta("topology"):
			topology = copy.get_meta("topology")
	else:
		topology = await _fetch_reference_topology(excluded)
		if session != my_session or table.table_copy != copy:
			return # the sketch was left, or the part changed, while the answer was on its way
	if topology.is_empty():
		return
	var refs := PartReferences.build(topology, plane)
	if refs.is_empty():
		return
	part_refs = refs
	session.references_ok = true
	view.set_references(part_refs)
	if view_is_filtered() or not excluded.is_empty():
		table.set_status("%s The part's corners and edges are the ones this sketch sees: features built after it do not count, hidden ones do." % _sketch_hint())


func _reference_excluded_ids() -> Array:
	## The features the backend leaves out when it resolves this sketch's references: every one after the sketch in the history (the sketch's causal snapshot).
	## None for a sketch that is not in the list yet (a new one: it is the last thing built).
	if session == null or session.feature_id == "":
		return []
	var at: int = table.build.index_of(session.feature_id)
	return [] if at < 0 else BuildTree.rolled_back_ids(table.build.features, at)


func _fetch_reference_topology(excluded: Array) -> Dictionary:
	## The part's topology (body id -> edges / vertices ...) with the features after the sketch left out, from the backend; {} if it cannot be had.
	if api == null or part_id == "":
		return {}
	if api.has_method("supports_view_filters") and not await api.supports_view_filters():
		table.set_status("This backend can't give the part as it was at this sketch, so the part's own corners and edges aren't offered here.")
		return {}
	var path := "/document/parts/%s/assembly-mesh.glb?quality=0.5&include_hidden_bodies=true" % part_id # (a hidden body's edges are references like any other)
	for id in excluded:
		path += "&rollback_excluded_feature_ids=%s" % str(id).uri_encode()
	var fetched: Dictionary = await api.fetch_bytes(path)
	if not fetched["ok"]:
		table.set_status("Couldn't read the part as this sketch sees it: %s" % str(fetched["error"]))
		return {}
	var parsed: Dictionary = table._main.mesh_from_glb(fetched["bytes"])
	if not parsed["ok"]:
		return {}
	return HiddenBodies.whole_in(parsed["mesh"], parsed["metas"])["topology"]


func sheet_reaches(world_point: Vector3) -> bool:
	## True if a world point is over the canvas window (inside its rectangle, within about 12 cm of its plane): a grip there takes the canvas.
	if session == null or view == null or table.table_copy == null:
		return false
	var local: Vector3 = table.table_copy.global_transform.affine_inverse() * world_point
	var plane: Dictionary = session.plane
	var off_plane: float = absf((local - (plane["origin"] as Vector3)).dot(plane["n"] as Vector3)) * table.effective_scale()
	return off_plane <= 0.12 and view.contains(SketchMath.to_sheet(local, plane))


func sketch_bounds() -> Rect2:
	## The sketch's extent in sheet mm: its points and the origin, with a margin; before anything is drawn, the part's own extent on the plane.
	var plane: Dictionary = session.plane
	var lo := Vector2(INF, INF)
	var hi := Vector2(-INF, -INF)
	for id in session.points:
		var p: Vector2 = session.points[id]
		lo = lo.min(p)
		hi = hi.max(p)
	if lo.x == INF or session.entity_count() == 0:
		var aabb: AABB = table.part_box()
		var c := SketchMath.to_sheet(aabb.get_center(), plane)
		var half := aabb.size.length() * 0.5
		return Rect2(c - Vector2(half, half), Vector2(half, half) * 2.0)
	var size := hi - lo
	var pad := maxf(size.x, size.y) * 0.1 + 1.0
	return Rect2(lo - Vector2(pad, pad), size + Vector2(pad, pad) * 2.0)


func _sync_deck() -> void:
	table.ui.set_sketching(session != null)


func _follow_window() -> void:
	## The sketch window is fixed in the world while the part pans and zooms under it: every frame, tell the view which sketch spot is now
	## at the window's middle and how big the part is. A zoom also rebuilds the drawing (a few times a second at most, see _settle_canvas).
	if view == null or not is_instance_valid(view) or table.effective_scale() <= 0.0:
		return
	var local: Vector3 = table.table_copy.global_transform.affine_inverse() * table.to_global(table.window_anchor)
	if view.set_frame(table.effective_scale(), SketchMath.to_sheet(local, session.plane)):
		_canvas_stale = true
	var plane: Dictionary = session.plane
	var turn: Basis = table.table_copy.global_transform.basis
	clip.update(table.to_global(table.window_anchor), turn * (plane["x"] as Vector3), turn * (plane["y"] as Vector3), turn * (plane["n"] as Vector3), table.sheet_window_m)


func plane_uv_at(world_point: Vector3) -> Vector2:
	## Where a world point is over the sketch plane, in sketch uv: its height off the plane is dropped.
	return SketchMath.to_sheet(table.table_copy.global_transform.affine_inverse() * world_point, session.plane)


func _settle_canvas() -> void:
	if not _canvas_stale or view == null or not is_instance_valid(view):
		return
	var now := Time.get_ticks_msec()
	if now - _canvas_msec < 70:
		return
	_canvas_msec = now
	_canvas_stale = false
	_refresh_view()


static func _vertices_on_plane(part: Node3D, plane: Dictionary) -> Array:
	## The part's vertices lying in the sketch plane, as sheet positions: snap targets (the corners of the face you're on).
	var out: Array = []
	if not part.has_meta("topology"):
		return out
	for body_id in (part.get_meta("topology") as Dictionary):
		for index in (part.get_meta("topology")[body_id]["vertices"] as Dictionary):
			var v: Vector3 = part.get_meta("topology")[body_id]["vertices"][index]
			if absf((v - (plane["origin"] as Vector3)).dot(plane["n"])) < 0.05:
				out.append(SketchMath.to_sheet(v, plane))
	return out


func _on_fully_constrained() -> void:
	UiFeedback.haptic(table._right, "confirm") # the sketch has just become fully constrained (the mates tool ticks the hand the same way)


func _on_session_changed() -> void:
	var selection_key := str(session.selection.map(func(e): return "%s:%s" % [e["kind"], e["id"]])) if session != null else ""
	if selection_key != _menu_key:
		_menu_key = selection_key
		_font_list_open = false
	_refresh_view()
	_update_options()
	sync_undo_redo()
	_sync_part_selection() # T6: the drawer carries the sketch selection's options
	var summary: String = session.constraint_summary() if session != null else ""
	if summary != _state_shown:
		_state_shown = summary
		if state == "sketch":
			table.set_status(_sketch_hint()) # the status line carries the DOF


func refresh_sketch_view() -> void:
	## The sketch drawn again (a drawing setting changed: the deck's Colours switch).
	_refresh_view()


func _refresh_view() -> void:
	if view == null or session == null:
		return
	view.show_dimensions = table.build.visibility.is_on(Visibility.DIMENSIONS) # the drawer's Dims / Constr. tiles: only this open sketch's own glyphs
	view.show_constraints = table.build.visibility.is_on(Visibility.CONSTRAINTS)
	dim_flow.sync(session)
	view.ghosts_hidden = table.active_tool == "dimension" and not dim_flow.show_all # S5: the Dimension tool shows one candidate, at the laser
	view.rebuild(session, session.selection, _hover_entity, session.ghosts) # F3: the drawing and its dimensions, made once
	_dim_last_uv = null
	_update_dimension_preview(_hover_uv)
	var keep_id: String = session.merge_keep_id() if table.active_tool == SELECT_TOOL else ""
	view.set_keep_ring(session.points[keep_id] if keep_id != "" else null)
	if keep_id != _keep_shown:
		_keep_shown = keep_id
		if keep_id != "":
			table.set_status("Merge: %s stays." % session.describe_point(keep_id))


func refresh_sketch_hint() -> void:
	## The status line again (the Infer switch changed): a switch left off says so there.
	if state == "sketch" and session != null:
		table.set_status(_sketch_hint())


func _sketch_hint() -> String:
	var def = table.registry.tool_def(table.active_tool) if table.active_tool != "" else null
	var hint := "Pull the trigger on anything in the sketch to change or delete it, or pick a tool to draw."
	if def != null and def.hint != "":
		hint = def.hint
	var warning: String = session.reference_warning() if session != null else ""
	var summary: String = session.constraint_summary() if session != null else ""
	if summary != "":
		hint = "%s  %s" % [summary, hint]
	if not table.infer_enabled:
		hint = "Infer off: nothing is added automatically.  " + hint # a toggle left off explains itself
	return hint if warning == "" else "%s  %s" % [warning, hint]


func _pull_annotation(hit: Dictionary) -> void:
	## T5: a pull on a dimension label or constraint glyph selects it (a second pull on the selected one lets it go). A quick second pull on a
	## DIMENSION opens the number pad at once: the common thing to do with one.
	var key := "%s:%s" % [hit["kind"], hit["id"]]
	var now := Time.get_ticks_msec()
	if str(hit["kind"]) == "dimension" and key == str(_last_pull["key"]) and now - int(_last_pull["ms"]) <= DOUBLE_PULL_MS:
		_last_pull = {"key": "", "ms": 0}
		if not session.is_annotation_selected("dimension", str(hit["id"])):
			session.toggle_annotation("dimension", str(hit["id"]))
		_edit_dimension_value(str(hit["id"]))
		return
	_last_pull = {"key": key, "ms": now}
	session.toggle_annotation(str(hit["kind"]), str(hit["id"]))
	table.set_status("%s selected: Edit value or Delete in the options row." % session.name_of(str(hit["kind"]), str(hit["id"])) if session.is_annotation_selected(str(hit["kind"]), str(hit["id"])) else "Let go.")


# --- F5 (S6): a label moved by holding the trigger on it ----------------------------------------------------------------

func _begin_label_hold(hit: Dictionary) -> void:
	## Called by the pull on a dimension label (Select): the hold starts only for a label that can be placed (not a reference dimension, which the backend gives no place
	## to). The pull itself is unchanged: it selects, and a second quick one opens the pad. If the laser then moves further than a pick's reach with the trigger still down,
	## `label_drag_move` turns it into a drag; releasing before that leaves a plain pull. This is also where S10's point drag plugs in (the same hold, a point under the laser).
	_label_hold = {}
	if str(hit.get("kind", "")) != "dimension" or session == null or session.label_candidate(str(hit["id"])).is_empty() or _hover_uv == null:
		return
	_label_hold = {"kind": "label", "id": str(hit["id"]), "press": _hover_uv, "was_selected": session.is_annotation_selected("dimension", str(hit["id"])), "dragging": false, "place": {}}


func label_dragging() -> bool:
	return not _label_hold.is_empty() and str(_label_hold["kind"]) == "label" and bool(_label_hold["dragging"])


func point_dragging() -> bool:
	return not _label_hold.is_empty() and str(_label_hold["kind"]) == "point" and bool(_label_hold["dragging"])


func intent_drag_move(uv: Variant) -> void:
	## INTENT drag_move: one frame of the hold in progress, the pointing ray at `uv` on the sheet (null: off it). A label or a point follows it.
	if _label_hold.is_empty():
		return
	if str(_label_hold["kind"]) == "point":
		_point_drag_move(uv)
	elif uv != null:
		label_drag_move(uv)


func label_drag_move(uv: Vector2) -> void:
	## One frame of a label drag (the laser at `uv`, sketch mm): past a pick's reach from where the trigger went down it starts, then the label follows the laser, drawn
	## where it would be saved (the placement the flat app reads, DimensionPreview.placement_at). A pointer that gives no placement leaves the label where it was.
	if _label_hold.is_empty() or session == null or view == null:
		return
	var id := str(_label_hold["id"])
	if not bool(_label_hold["dragging"]):
		if uv.distance_to(_label_hold["press"]) <= _reach_mm("pick"):
			return
		_label_hold["dragging"] = true
		if table.keyboard_open():
			table.close_keyboard() # a second quick pull that turned into a drag: the pad it opened is not wanted
		_last_pull = {"key": "", "ms": 0}
		if not session.is_annotation_selected("dimension", id):
			session.toggle_annotation("dimension", id) # a grabbed label is lit as a selected one
		UiFeedback.haptic(table._right, "press")
		table.set_status("Moving the label: let go of the trigger to drop it, B to put it back.")
	var g: Dictionary = session.label_candidate(id)
	if g.is_empty():
		return
	var place: Dictionary = DimensionPreview.placement_at(session, g, uv)
	if place.is_empty() or place == _label_hold["place"]:
		return
	_label_hold["place"] = place
	session.label_override[id] = place
	view.show_ghosts(session.ghosts) # redraws the dimensions with the label at the laser


func _on_right_released(action: String) -> void:
	if action == table.click_action and sketch3d.is_open():
		sketch3d.release()
	if action == table.click_action and not _label_hold.is_empty():
		await intent_drag_end()


func _end_label_hold() -> void:
	## The trigger came up: a drag saves the placement (and says if it couldn't); a hold that never moved was only a pull.
	var hold := _label_hold
	_label_hold = {}
	if hold.is_empty() or not bool(hold["dragging"]) or session == null:
		return
	var id := str(hold["id"])
	var place: Dictionary = hold["place"]
	if place.is_empty():
		session.label_override.erase(id)
		_refresh_view()
		return
	var result: Dictionary = await session.move_label(id, place)
	if bool(result["ok"]):
		UiFeedback.haptic(table._right, "confirm")
		table.set_status("Label moved.")
		sync_undo_redo()
	else:
		UiFeedback.haptic(table._right, "error")
		if str(result["message"]) != "":
			table.set_status(str(result["message"]))
	_refresh_view()


func _cancel_label_hold() -> void:
	if str(_label_hold.get("kind", "label")) == "point":
		_cancel_point_hold()
		return
	var id := str(_label_hold.get("id", ""))
	_label_hold = {}
	if session != null and id != "":
		session.label_override.erase(id)
	table.set_status(_sketch_hint())
	UiFeedback.haptic(table._right, "close")
	_refresh_view()


# --- F6 (S10): a sketch point moved by holding the trigger on it ---------------------------------------------------------

func _point_beats_annotation() -> bool:
	## The nearer-hit rule (parity plan section 5): the laser is on a label (or glyph) AND on a sketch point of its own. The nearer to the laser wins: the label's CENTRE
	## against the point, and a tie goes to the point. Only a point competes: a line or a circle beside a label still gives way to it (a label sits next to its line).
	if str(_hover_entity.get("kind", "")) != "point" or _hover_entity.has("ref") or _hover_annotation.is_empty():
		return false
	return float(_hover_entity.get("distance", INF)) <= float(_hover_annotation.get("distance", INF))


func _begin_point_hold(hit: Dictionary) -> void:
	## Called by the Select pull on a sketch point (not the part's own corner, which is not the sketch's). The pull itself is the plain one. A point that is pinned (the origin,
	## a reference, a point the part or a Fix holds) gets a hold that says so if it is dragged and moves nothing.
	if _label_hold.is_empty() and str(hit.get("kind", "")) == "point" and not hit.has("ref") and session != null and session.points.has(str(hit["id"])) and _hover_uv != null:
		_label_hold = {"kind": "point", "id": str(hit["id"]), "press": _hover_uv, "dragging": false, "pinned": str(hit["id"]) in PointDrag.pinned_ids(session), "said": false, "structure": "pending"}
		_prefetch_structure(str(hit["id"]), _label_hold)


func _prefetch_structure(point_id: String, hold: Dictionary) -> void:
	## F8: a shape point's drag is clamped only when a user constraint touches the shape, which needs the shape's structural constraint ids; the sketch state does not carry them,
	## so one GET at the press fetches them. The drag waits for it (it is a few milliseconds, and the laser has to move past a pick's reach first).
	var s = session
	await s.load_shape_structure(point_id)
	hold["structure"] = "ready"


func _begin_line_hold(hit: Dictionary) -> void:
	## F8: the Select pull on a sketch line (not a reference). The pull itself is the plain one (it selects the line); if the trigger stays held and the laser moves, both ends
	## move together (a rigid drag; a polygon edge or a slot side drags its first point, as the flat app does). An axis Line of the origin (docs/origin-scope.md 5.4) is held in
	## place: a hold that says so, moves nothing and never starts a drag (the backend refuses too).
	if _label_hold.is_empty() and str(hit.get("kind", "")) == "line" and not hit.has("ref") and session != null and session.is_axis_line(str(hit.get("id", ""))) and _hover_uv != null:
		_label_hold = {"kind": "point", "id": str(hit["id"]), "line": str(hit["id"]), "press": _hover_uv, "dragging": false, "pinned": true, "said": false, "structure": "ready", "axis": true}
		return
	if _label_hold.is_empty() and str(hit.get("kind", "")) == "line" and not hit.has("ref") and session != null and session.lines.has(str(hit["id"])) and _hover_uv != null:
		_label_hold = {"kind": "point", "id": str(hit["id"]), "line": str(hit["id"]), "press": _hover_uv, "dragging": false, "pinned": false, "said": false, "structure": "pending"}
		_prefetch_structure(str(session.lines[str(hit["id"])]["a"]), _label_hold)


func _point_drag_move(uv: Variant) -> void:
	## One frame of a point hold: past a pick's reach from where the trigger went down it becomes a drag (the projector starts from the sketch as it is), then each frame
	## the accepted answer is laid over the points and the sketch redrawn. A pinned point never starts one.
	if session == null or view == null:
		return
	if not bool(_label_hold["dragging"]):
		if not uv is Vector2 or (uv as Vector2).distance_to(_label_hold["press"]) <= _reach_mm("pick"):
			return
		if bool(_label_hold["pinned"]):
			if not bool(_label_hold["said"]):
				_label_hold["said"] = true
				UiFeedback.haptic(table._right, "error")
				table.set_status("That line is an axis of the sketch's origin: it is held in place." if _label_hold.has("axis") else "That point is held in place (the origin, the part, or a Fix): it does not move.")
			return
		if session.busy:
			# C2: the sketch is still saving something (the last drop's solve, say): a drag started now would be dropped with nothing said. Said once; the drag starts when it is free.
			if not bool(_label_hold.get("busy_said", false)):
				_label_hold["busy_said"] = true
				UiFeedback.haptic(table._right, "error")
				table.set_status(BUSY_NOTE)
			return
		if not point_drag.begin(session, str(_label_hold["id"]), _label_hold["press"]):
			return
		_label_hold["dragging"] = true
		drag_redraw_ms = []
		if table.keyboard_open():
			table.close_keyboard()
		_last_pull = {"key": "", "ms": 0}
		UiFeedback.haptic(table._right, "press")
		var what := "line" if _label_hold.has("line") and point_drag.grabbed.size() == 2 else ("shape" if point_drag.shape_kind != "" else "point")
		table.set_status("Moving the %s: let go of the trigger to drop it, B to put it back." % what)
	var changed: Array = point_drag.step(uv)
	if changed.is_empty():
		return
	for id in changed:
		var p: Array = point_drag.accepted_point(str(id))
		session.points[str(id)] = Vector2(p[0], p[1])
	var t0 := Time.get_ticks_usec()
	view.redraw_moved(session, changed) # F3: only the drawing of the moved points (the drop's refresh redraws everything)
	drag_redraw_ms.append(float(Time.get_ticks_usec() - t0) / 1000.0)


func _end_point_hold() -> void:
	## The trigger came up: a drag is sent as the wish (one solve-and-refresh) and the backend's answer is what the sketch shows; a hold that never moved was only a pull.
	var hold := _label_hold
	_label_hold = {}
	if hold.is_empty() or not bool(hold["dragging"]) or session == null:
		return
	var drop: Dictionary = point_drag.finish()
	var result: Dictionary = await session.drop_points(drop)
	if session == null:
		return
	if bool(result["ok"]) and str(result["message"]) == "" and not bool(result.get("moved", true)):
		# C2 / B3 (b): nothing moved (a straight chain, a point the constraints hold): no "Point moved." and no confirm buzz
		UiFeedback.haptic(table._right, "error")
		table.set_status("That %s can't move that way." % ("line" if hold.has("line") else "point"))
	elif bool(result["ok"]) and str(result["message"]) == "":
		UiFeedback.haptic(table._right, "confirm")
		table.set_status("Line moved." if hold.has("line") and point_drag.grabbed.size() == 2 else ("Shape moved." if point_drag.shape_kind != "" else "Point moved."))
	else:
		UiFeedback.haptic(table._right, "error")
		if str(result["message"]) != "":
			table.set_status(str(result["message"]))
	sync_undo_redo()
	_refresh_view()


func _cancel_point_hold() -> void:
	point_drag.cancel() # an answer still being computed is dropped when it lands
	_label_hold = {}
	if session != null:
		session.restore_points()
	table.set_status(_sketch_hint())
	UiFeedback.haptic(table._right, "close")
	_refresh_view()


func _edit_dimension_value(id: String) -> void:
	var current: Dictionary = session.dimension_value(id)
	if not bool(current["ok"]):
		return
	table.open_keyboard("%.2f" % float(current["value"]), func(text: String) -> void: await edit_dimension_typed(id, text),
		{"title": "Dimension (%s)" % str(current["unit"])})


func edit_dimension_typed(id: String, text: String) -> void:
	## The number pad came back for an existing dimension: a plain number above zero, else the status line says why.
	var cleaned := text.strip_edges()
	if not cleaned.is_valid_float():
		table.set_status("That isn't a number.")
		UiFeedback.haptic(table._right, "error")
		return
	var result: Dictionary = await session.edit_dimension(id, cleaned.to_float())
	if bool(result["ok"]) and str(result["message"]) != "":
		UiFeedback.haptic(table._right, "error") # kept, but the sketch no longer solves: the red parts say where
		table.set_status(str(result["message"]))
		sync_undo_redo()
	elif bool(result["ok"]):
		UiFeedback.haptic(table._right, "confirm")
		table.set_status("Dimension changed.")
		sync_undo_redo()
	elif str(result["message"]) != "":
		table.set_status(str(result["message"]))
		UiFeedback.haptic(table._right, "error")


func intent_select() -> void:
	## INTENT select: the pointing ray's "pull" at what it rests on (a pick, a drop, a pad, a menu): the trigger today, a pinch for a hand. The ray is `_hover_sketch`'s.
	await _sketch_trigger()


func intent_drag_begin(hit: Dictionary) -> void:
	## INTENT drag_begin: a hold starts on `hit` (a dimension label or a sketch point; anything else starts none). `intent_select` calls it for the pull's own hit; a
	## hand's pinch-and-move reaches it the same way, since the pull below it is the plain one and the hold only becomes a drag in `intent_drag_move`.
	match str(hit.get("kind", "")):
		"point":
			_begin_point_hold(hit)
		"line":
			_begin_line_hold(hit) # F8
		"dimension", "constraint":
			_begin_label_hold(hit)


func intent_drag_end() -> void:
	## INTENT drag_end: the pinch / trigger came up: a drag is dropped (saved), a hold that never moved was only a pull.
	if _label_hold.is_empty():
		return
	if str(_label_hold.get("kind", "label")) == "point":
		await _end_point_hold()
	else:
		await _end_label_hold()


func intent_cancel_drag() -> bool:
	## INTENT cancel (1 of 2): put a dragged label or point back where it was. False when nothing was being dragged.
	if _label_hold.is_empty() or not bool(_label_hold["dragging"]):
		return false
	_cancel_label_hold()
	return true


func intent_back(from_button := false) -> bool:
	## INTENT back (2 of 2): one step back in the dimension flow (the pad to the preview, the preview to picking). B is this with the laser on the sheet; a button is this
	## with `from_button` (the laser is on the deck then, so the sheet need not be hovered). False when there was nothing to step back from.
	return dimension_step_back(from_button)


func intent_cancel() -> bool:
	## INTENT cancel / back in one: the drag first, else the step back.
	return intent_cancel_drag() or intent_back()


func intent_step(step: int) -> bool:
	## INTENT next (+1) / previous (-1): the previewed dimension kind steps, wrapping. False when no preview is live.
	if session == null or table.active_tool != "dimension" or not dim_flow.live():
		return false
	var key := dim_flow.cycle(session, _hover_uv, step)
	if key == "":
		return false
	UiFeedback.haptic(table._right, "press")
	table.set_status("%s." % str(session.ghost(key).get("label", key)))
	_dim_last_uv = null
	_update_dimension_preview(_hover_uv)
	_update_options()
	return true


func intent_adjust(x: float) -> bool:
	## INTENT adjust: an analogue push left / right (the right stick; a hand's slider) steps the kind once per flick (-1 .. 1, back near the middle to re-arm).
	## True when a step was taken.
	var step := dim_flow.stick(x)
	return step != 0 and intent_step(step)


func _sketch_trigger() -> void:
	if session == null or _hover_uv == null:
		return
	if session.busy:
		if table.active_tool == SELECT_TOOL:
			# C2: a pull while the sketch is saving (the last drop's solve, say) used to do nothing, silently: say so
			UiFeedback.haptic(table._right, "error")
			table.set_status(BUSY_NOTE)
		return
	var tool: String = table.active_tool
	if SKETCH_TOOLS.has(tool):
		if _snap.is_empty():
			return
		var pick := {"uv": _snap["uv"], "id": _snap["id"]}
		if not (_snap.get("infer", {}) as Dictionary).is_empty():
			pick["infer"] = _snap["infer"] # a relationship the shape is inferred to have (a line end's axis, parallel, tangent...; a centre's concentric)
		if _snap.has("ref"):
			pick["ref"] = _snap["ref"] # a corner of the part: made a pinned point that follows the part when the shape is made
		if _snap.has("target"):
			pick["target"] = _snap["target"] # the sketch's own line, circle or arc this lands on or in the middle of: the new point is held there
			pick["snap"] = _snap["kind"]
		await session.tap(pick)
		if tool == "spline":
			_update_options() # the Finish button counts the points
	elif tool == SELECT_TOOL and repick_point != "":
		await _do_repick()
	elif tool == "dimension" and not dim_flow.show_all:
		# S5: a pull on another entity changes the pick; on empty sheet it drops the previewed dimension (with the pad open: back to the preview)
		if dim_flow.stage == "pad" and _hover_entity.is_empty():
			dimension_step_back()
		elif not _hover_entity.is_empty():
			await session.select(_hover_entity)
		elif dim_flow.live():
			await _drop_dimension()
		else:
			session.clear_selection()
	elif tool == "dimension" or tool == SELECT_TOOL:
		var ghost: String = view.ghost_near(session.ghosts, _hover_uv, _reach_mm("ghost"))
		if tool == SELECT_TOOL and ghost == "" and not _hover_annotation.is_empty():
			intent_drag_begin(_hover_annotation) # the pull below is the plain one; if the trigger stays held and the laser moves, it becomes a drag (F5)
			await _pull_annotation(_hover_annotation)
		elif ghost != "":
			if bool(session.ghost(ghost).get("driven", false)):
				await _keep_driven(ghost)
			else:
				_type_dimension(ghost)
		elif not _hover_entity.is_empty():
			var picked: Dictionary = _hover_entity
			if tool == SELECT_TOOL:
				var other: Dictionary = session.stacked_alternative(picked, _reach_mm("pick") * 0.25)
				if not other.is_empty():
					picked = other # a second pull on a stack of points takes the other one
				intent_drag_begin(picked) # F6: held and moved, a sketch point drags
			await session.select(picked)
		else:
			session.clear_selection()
	elif tool == "trim":
		if not _hover_entity.is_empty() and str(_hover_entity.get("kind", "")) in ["line", "circle", "arc"]:
			await session.trim_at(_hover_entity, _hover_uv)
	elif tool == "offset":
		if not _hover_entity.is_empty():
			var signed := float(options["offset_dist"]) * (-1.0 if bool(options["offset_flip"]) else 1.0)
			await session.offset_entity(_hover_entity, signed)
			sync_undo_redo()
	elif tool == "revolve":
		if not _hover_entity.is_empty() and str(_hover_entity.get("kind", "")) == "line":
			revolve_axis = str(_hover_entity["id"])
			session.selection = [{"kind": "line", "id": revolve_axis}] # lit as the axis
			session.changed.emit()
			table.set_status("That line is the axis. Set Boss or Cut and the angle, then Apply.")
			_update_options()
			schedule_preview()
	elif CONSTRAIN_TOOLS.has(tool):
		if not _hover_entity.is_empty():
			await session.select(_hover_entity)


# --- Flagged references: lost, or may have moved (the backend's answer, after an upstream edit) ---------------------

func _start_repick() -> void:
	## "Fix": walks the flagged reference points (lost first) one by one. For each, point at the corner of the part (or the centre of the hole) it
	## should follow and pull the trigger; everything built on the point stays on it.
	if session == null:
		return
	_repick_queue = session.flagged_references()
	if _repick_queue.is_empty():
		return
	_set_repick(str(_repick_queue[0]["point_id"]))


func _set_repick(point_id: String) -> void:
	repick_point = point_id
	if view != null:
		view.repick_point = point_id
	_refresh_view()
	_update_options()
	var row := _repick_row()
	var wants_hole: bool = str(row.get("kind", "vertex")) == "circle_centre"
	var why := str(row.get("reason", ""))
	table.set_status("%s (%d to do). Point at %s of the part that this point should follow, then pull the trigger.%s" % [
		"Lost" if str(row.get("status", "")) == "lost" else "May have moved", _repick_queue.size(),
		"the centre of the hole" if wants_hole else "the corner", (" Why: %s." % why.replace("_", " ")) if why != "" else ""])


func _repick_row() -> Dictionary:
	for row in _repick_queue:
		if str(row["point_id"]) == repick_point:
			return row
	return {}


func _stop_repick(message: String = "") -> void:
	repick_point = ""
	_repick_queue.clear()
	if view != null:
		view.repick_point = ""
	_refresh_view()
	_update_options()
	if message != "":
		table.set_status(message)


func _do_repick() -> void:
	## The trigger while re-picking: the part's corner or hole under the laser becomes what the flagged point follows.
	var ref: Dictionary = _hover_entity.get("ref", {}) if _hover_entity.get("ref") is Dictionary else {}
	if ref.is_empty():
		table.set_status("Point at a corner of the part (or the centre of a hole), then pull the trigger.")
		UiFeedback.haptic(table._right, "error")
		return
	var done_point := repick_point
	var result: Dictionary = await session.reattach(done_point, ref)
	if not bool(result["ok"]):
		table.set_status(str(result["message"]))
		UiFeedback.haptic(table._right, "error")
		return
	UiFeedback.haptic(table._right, "confirm")
	_repick_queue = _repick_queue.filter(func(row) -> bool: return str(row["point_id"]) != done_point)
	var still: Array = session.flagged_references().filter(func(row) -> bool: return _repick_queue.any(func(q) -> bool: return str(q["point_id"]) == str(row["point_id"])))
	if still.is_empty():
		_stop_repick("References fixed. Press Exit sketch to rebuild the part from the sketch.")
		return
	_repick_queue = still
	_set_repick(str(_repick_queue[0]["point_id"]))


func _keep_moved() -> void:
	## "Keep moved ones": the user looked and the corners the backend found again are the right ones.
	var kept := 0
	for row in session.flagged_references():
		if str(row["status"]) == "potentially_moved":
			var result: Dictionary = await session.confirm_reference(str(row["point_id"]))
			kept += 1 if bool(result["ok"]) else 0
	table.set_status("Kept %d reference(s)." % kept if kept > 0 else "Nothing to keep.")
	_refresh_view()
	_update_options()


func _keep_driven(ghost_key: String) -> void:
	## A candidate between two pinned things has no value to type (nothing could move): pointing at it keeps it as a reference dimension.
	var result: Dictionary = await session.confirm_ghost(ghost_key, 0.0)
	if bool(result["ok"]):
		UiFeedback.haptic(table._right, "confirm")
		table.set_status("Reference dimension kept (in brackets: it measures, it does not drive). Undo takes it back.")


func _type_dimension(ghost_key: String) -> void:
	var g: Dictionary = session.ghost(ghost_key)
	if g.is_empty():
		return
	table.open_keyboard("%.2f" % float(g["value"]), func(text: String) -> void: await dimension_typed(ghost_key, text),
		{"title": "%s (%s)" % [g["label"], g["unit"]]})


func dimension_typed(ghost_key: String, text: String, dropped: Dictionary = {}) -> void:
	## The numeric pad came back with `text`. Rejects anything that isn't a plain number; the session rejects zero and below. `dropped`: the candidate
	## as a drop froze it (S5: its side and placement are made with it).
	var cleaned := text.strip_edges()
	if not cleaned.is_valid_float():
		table.set_status("That isn't a number.")
		UiFeedback.haptic(table._right, "error")
		if not dropped.is_empty():
			dim_flow.step_back(session) # (the pad has closed: back to the preview, to drop it again)
		return
	var result: Dictionary = await session.confirm_ghost(ghost_key, cleaned.to_float(), dropped)
	if not dropped.is_empty():
		dim_flow.sync(session)
		if dim_flow.stage == "pad":
			# refused: back to the preview. A plain refusal (a bad value, a conflict) keeps the candidate to drop again; one refused as already
			# implied (part 4a) is no longer offered, so this steps back to the selection's other candidates (or to picking with none left).
			dim_flow.step_back(session)
		_dim_last_uv = null
		_update_dimension_preview(_hover_uv)
	if bool(result["ok"]):
		UiFeedback.haptic(table._right, "confirm")
		table.set_status(str(result["message"]) if str(result["message"]) != "" else "Dimension set.") # (a kept dimension's warning, 4c)


# --- S5: the Dimension tool's preview at the laser, the kind on the stick or the options row, the drop, B one step back -------------------

func _update_dimension_preview(uv: Variant) -> void:
	## Draws the one candidate at the laser (dimension_preview.gd), or the dropped one while the pad is open. A pad closed with its own Cancel goes
	## back to the preview.
	if view == null or session == null:
		return
	if dim_flow.stage == "pad" and not table.keyboard_open():
		dim_flow.step_back(session)
		_dim_last_uv = null
	var want: Dictionary = {}
	if table.active_tool == "dimension":
		if dim_flow.stage == "pad":
			want = dim_flow.frozen
		elif dim_flow.live():
			if uv == null:
				return # off the sheet: the preview stays where it was last
			if _dim_last_uv != null and (uv as Vector2).distance_to(_dim_last_uv) < 0.001 / view.canvas_scale:
				return # (the laser has not moved a millimetre in the world)
			var before := str(_dim_shown.get("key", ""))
			want = dim_flow.preview(session, uv, _reach_mm("pick"))
			_dim_last_uv = uv
			if str(want.get("key", "")) != before:
				_update_options.call_deferred() # the cursor rule changed the kind: the options row lights it
	if want.is_empty() and _dim_shown.is_empty():
		return
	_dim_shown = want
	view.show_dimension_preview(want)


func _drop_dimension() -> void:
	## The trigger on empty sheet with a preview live: kind, placement and side are frozen and the number pad opens (a driven one is kept at once).
	var g: Dictionary = dim_flow.drop(session, _hover_uv, _reach_mm("pick"))
	if g.is_empty():
		return
	if bool(g.get("driven", false)):
		await _keep_driven(str(g["key"]))
		dim_flow.sync(session)
		return
	_dim_shown = g
	view.show_dimension_preview(g)
	var key := str(g["key"])
	var dropped := g.duplicate(true)
	table.open_keyboard("%.2f" % float(g["value"]), func(text: String) -> void: await dimension_typed(key, text, dropped),
		{"title": "%s (%s)" % [g["label"], g["unit"]]})
	table.set_status("%s dropped: type the value. B goes back to move it." % str(g["label"]))
	_update_options()


func dimension_owns_b(from_button := false) -> bool:
	## F4: B is "one step back" with the Dimension tool while the pad is open, or while something is picked and the laser is on the sheet.
	if session == null or table.active_tool != "dimension":
		return false
	return dim_flow.stage == "pad" or ((from_button or (hovering and _hover_uv != null)) and not session.selection.is_empty())


func dimension_step_back(from_button := false) -> bool:
	## B: the pad back to the preview (the pad closes), the preview back to picking (the pick is let go). False if there was nothing to step back from.
	if not dimension_owns_b(from_button):
		return false
	var was := dim_flow.stage
	var to := dim_flow.step_back(session)
	if to == "":
		return false
	if was == "pad":
		table.close_keyboard()
		table.set_status("Back to the preview: aim, then pull on empty sheet to drop it.")
	else:
		table.set_status(_sketch_hint())
	UiFeedback.haptic(table._right, "close")
	_dim_last_uv = null
	_update_dimension_preview(_hover_uv)
	_update_options()
	return true


func dimension_stick(stick: Vector2) -> bool:
	## F3, called by table_manip.gd's drive_input while the table is engaged: the right stick left / right steps the previewed kind while a preview
	## is live and the laser is on the sheet, except when Orbit lock is off and a hand grips (then the stick turns the part: DimensionPreview.owns_stick,
	## owner decision 1). True when the stick is the preview's (the part must not turn with it).
	if sketch3d.stick(stick):
		return true # the locks of a 3D sketch, while the hand is on it
	if session == null or table.active_tool != "dimension" or not DimensionPreview.owns_stick(dim_flow.live(), hovering and _hover_uv != null, table.manip.grip_count() > 0, table.sketch_locked()):
		dim_flow.stick(0.0)
		return false
	intent_adjust(stick.x)
	return true


func _dimension_options() -> Array:
	## The Properties panel's list with the Dimension tool (parity follow-ups F2, docs/parity-followups-investigation.md A2): a KIND group, one exclusive toggle
	## per kind that fits the pick, two to a line so every label reads, the previewed one lit (a press chooses it, which is the hand-ready step beside the stick;
	## with every candidate at once, a press types it), then a SHOW group with the "All candidates" toggle (F7). No Prev / Next / Back: a kind button is the
	## step, B has the pad's own Cancel and a second pull, and the list is never cut (the catalogue's largest has five kinds).
	var list: Array = []
	var current: String = dim_flow.frozen.get("key", "") if dim_flow.stage == "pad" else dim_flow.current_key(session, _hover_uv)
	for g in session.ghosts:
		list.append({"id": "dk:%s" % g["key"], "text": str(g["label"]), "toggle": true, "per_row": 2, "group": "Kind", "pressed": not dim_flow.show_all and str(g["key"]) == current})
	list.append({"id": "dk_all", "text": "All candidates", "toggle": true, "group": "Show", "pressed": dim_flow.show_all})
	return list


# --- Tools and the options row -------------------------------------------------------------

func on_tool_changed(tool_id: String) -> void:
	if sketch3d.is_open():
		if tool_id != "":
			sketch_3d_blocks("choose a tool")
			table.manager.deactivate.call_deferred()
		return
	if frame.is_open():
		frame.tool_changed(tool_id)
		return
	if tool_id != TableFrame.TOOL:
		frame.forget_start()
	_font_list_open = false
	bodies.clear() # the bodies another tool picked are not this tool's targets
	edge_limit = 0 # (Create Plane limits how many edges / corners it holds; no other tool does)
	vertex_limit = 0
	vertices.clear()
	plane_base2 = {}
	_targets_return = ""
	if state == "pick_extrude":
		set_state("sketch" if session != null else "pick_plane")
	reset_feature_picks()
	if tool_id in ["extrude", "sweep"]:
		load_server_features()
	guides.clear() # a loft's guides belong to the loft being made, not to the next tool
	guide_draft.clear()
	_guide_return = ""
	_guide_at = -1
	if (seed_sketch != "" or not seed_sketches.is_empty()) and tool_id != _seed_tool:
		seed_sketch = "" # the picked sketch was for another tool
		seed_sketches.clear()
	if state == "idle" and table.table_copy == null:
		return
	if session != null:
		session.set_tool(tool_id if (SKETCH_TOOLS.has(tool_id) or CONSTRAIN_TOOLS.has(tool_id) or tool_id == "dimension" or tool_id == SELECT_TOOL or tool_id == "revolve" or EDIT_TOOLS.has(tool_id)) else "")
		if tool_id == "revolve" and revolve_axis != "" and not revolve_axis.begins_with(ORIGIN_AXIS_PREFIX):
			session.selection = [{"kind": "line", "id": revolve_axis}]
		_refresh_view()
	if not editing.is_empty() and tool_id != str(editing["type"]):
		_clear_editing()
	if preview_feature_id != "" or preview.is_showing():
		cancel_preview() # another tool: what the last one was showing goes (a feature it made for the preview is deleted first, in order)
	if tools.has(tool_id):
		tools[tool_id].on_activated(self)
		_update_options()
		schedule_preview()
		return
	match tool_id:
		"":
			if state in PICK_STATES or state == "extrude":
				set_state("sketch" if session != null else "pick_plane")
			if session != null and state == "sketch":
				_reselect_if_idle.call_deferred() # T5: with a sketch open, putting a tool down leaves you in the no-tool state: pull on anything to select it
		_:
			if state in PICK_STATES or state == "extrude":
				set_state("sketch" if session != null else "pick_plane")
			if session == null and (SKETCH_TOOLS.has(tool_id) or CONSTRAIN_TOOLS.has(tool_id) or EDIT_TOOLS.has(tool_id) or tool_id in ["dimension", SELECT_TOOL]):
				table.set_status("Pick a flat face or a reference plane to sketch on first.")
	_update_options()


func _reselect_if_idle() -> void:
	## T5: after a frame, if no tool took the place of the one just put down (choosing another tool deactivates the old one first), the Select tool is on again.
	if session != null and state == "sketch" and table.active_tool == "" and table.is_open():
		table.manager.activate(SELECT_TOOL)


func _update_options() -> void:
	if table == null or table.ui == null:
		return
	_update_option_list()
	table.props.set_selection(selection_summary())
	if markers != null and is_instance_valid(markers):
		markers.show_new(tools[table.active_tool].new_plane(self) if tools.has(table.active_tool) and session == null and not frame.is_open() else {})


func on_option_slid(option_id: String, to: float) -> void:
	if tools.has(table.active_tool) and not frame.is_open() and not sketch3d.is_open():
		tools[table.active_tool].handle_slide(self, option_id, to)
		_update_options()


func _update_option_list() -> void:
	var tool: String = table.active_tool
	var list: Array = []
	if sketch3d.is_open():
		table.ui.set_options(sketch3d.options())
		return
	if frame.is_open():
		table.ui.set_options(frame.options())
		return
	if not fixing.is_empty():
		var wanted: int = (fixing["paths"] as Array).size()
		var picked: int = edges.size() if str(fixing["kind"]) == "edge" else faces.size()
		table.ui.set_options([
			{"id": "fix_apply", "text": "Apply fix (%d of %d)" % [picked, wanted], "disabled": picked != wanted},
			{"id": "fix_clear", "text": "Clear"},
			{"id": "fix_cancel", "text": "Cancel"}])
		return
	if tools.has(tool):
		table.ui.set_options(tools[tool].options(self))
		return
	match tool:
		SELECT_TOOL:
			if session != null:
				list = _menu_options()
				var picked := _selected_text()
				if picked != "" and repick_point == "":
					list = _text_panel(session.texts[picked]) + ([] if _font_list_open else list)
				if repick_point != "":
					list = [{"id": "refs_next", "text": "Skip", "disabled": _repick_queue.size() < 2}, {"id": "refs_cancel", "text": "Stop fixing"}]
				elif list.is_empty() and not session.flagged_references().is_empty():
					list = [{"id": "refs_fix", "text": "Fix %d reference(s)" % session.flagged_references().size()}]
					if session.flagged_references().any(func(row): return str(row["status"]) == "potentially_moved"):
						list.append({"id": "refs_keep", "text": "Keep moved ones"})
		"dimension":
			if session != null:
				list = _dimension_options()
		"polygon":
			if session != null:
				list = [{"id": "sides_down", "text": "Fewer"}, {"id": "sides_label", "text": "%d sides" % session.polygon_sides, "disabled": true}, {"id": "sides_up", "text": "More"}]
		"line":
			if session != null:
				list = [{"id": "lm_ends", "text": "End to end", "toggle": true, "pressed": session.line_method == "ends"}, {"id": "lm_middle", "text": "From middle", "toggle": true, "pressed": session.line_method == "middle"}]
				if session.line_method == "ends":
					list.append({"id": "finish_line", "text": "Finish line"})
		"circle":
			if session != null:
				list = [{"id": "cm_centre", "text": "Centre", "toggle": true, "pressed": session.circle_method == "centre"}, {"id": "cm_three", "text": "3 points", "toggle": true, "pressed": session.circle_method == "three"}]
		"rectangle":
			if session != null:
				list = [{"id": "rm_corners", "text": "Corners", "toggle": true, "pressed": session.rect_method == "corners"}, {"id": "rm_centre", "text": "From centre", "toggle": true, "pressed": session.rect_method == "centre"},
					{"id": "rm_three", "text": "3 points", "toggle": true, "pressed": session.rect_method == "three"}]
		"spline":
			list = [{"id": "finish_spline", "text": "Finish spline (%d points)" % (session.pending.size() if session != null else 0), "disabled": session == null or session.pending.size() < 2}]
		"text":
			list = _text_panel(_new_text_values())
			for o in list:
				o["setting"] = true # (the tool's instructions stay above them)
		"offset":
			list = [{"id": "offset_dist", "text": "Distance %.2f mm" % float(options["offset_dist"])}, {"id": "offset_flip", "text": "Reverse", "toggle": true, "pressed": bool(options["offset_flip"])}]
	table.ui.set_options(list)


func _menu_options() -> Array:
	## The Select tool's contextual menu for what is selected: every item, in its groups (DIMENSIONS, RELATIONS, EDIT: sketch_selection.gd), none paged away.
	return session.menu()


func on_option(option_id: String) -> void:
	if sketch3d.is_open():
		sketch3d.on_option(option_id)
		return
	if frame.is_open():
		await frame.on_option(option_id)
		return
	if option_id.begins_with("text_") or option_id.begins_with("font:"):
		await _on_text_option(option_id)
		return
	if option_id == "fix_apply":
		await _finish_fix()
		return
	if option_id == "fix_clear":
		edges.clear()
		faces.clear()
		highlight.set_set(table.table_copy, [])
		_update_options()
		return
	if option_id == "fix_cancel":
		await _end_fix("Fix cancelled. The reference stays flagged.")
		return
	if option_id == "refs_fix":
		_start_repick()
		return
	if option_id == "refs_cancel":
		_stop_repick("Stopped. The flagged points stay as they are.")
		return
	if option_id == "refs_next":
		if _repick_queue.size() > 1:
			_repick_queue.push_back(_repick_queue.pop_front())
			_set_repick(str(_repick_queue[0]["point_id"]))
		return
	if option_id == "refs_keep":
		await _keep_moved()
		return
	if option_id.begins_with("dim:"):
		_type_dimension(option_id.substr(4))
		return
	if option_id.begins_with("dk:") and session != null:
		var key := option_id.substr(3)
		if dim_flow.show_all:
			_type_dimension(key)
		elif dim_flow.stage != "pad" and dim_flow.choose(session, key):
			_dim_last_uv = null
			_update_dimension_preview(_hover_uv)
		_update_options()
		return
	if option_id == "dk_all" and session != null:
		dim_flow.show_all = not dim_flow.show_all
		if dim_flow.show_all and dim_flow.stage == "pad":
			dimension_step_back()
		_refresh_view()
		_update_options()
		return
	if option_id == "edit_value" and session != null and session.annotations.size() == 1:
		_edit_dimension_value(str(session.annotations[0]["id"]))
		return
	if option_id == "diameter_toggle" and session != null and session.annotations.size() == 1:
		session.toggle_diameter(str(session.annotations[0]["id"])) # the flat app's Radius / Diameter switch: a way of reading the same radius
		_refresh_view()
		_update_options()
		return
	if option_id == "axis_toggle" and session != null and session.annotations.size() == 1:
		session.toggle_axis(str(session.annotations[0]["id"])) # semi / full: the same stored semi-axis, read the other way; saved in the label's `show`
		_refresh_view()
		_update_options()
		return
	if option_id == "angle_side" and session != null and session.annotations.size() == 1:
		var side: Dictionary = await session.set_angle_side(str(session.annotations[0]["id"]))
		if bool(side["ok"]) and str(side["message"]) == "":
			UiFeedback.haptic(table._right, "confirm")
			table.set_status("Angle side changed.")
		elif str(side["message"]) != "":
			UiFeedback.haptic(table._right, "error")
			table.set_status(str(side["message"]))
		sync_undo_redo()
		_refresh_view()
		_update_options()
		return
	if session != null and session.tool == SELECT_TOOL and option_id in SelectMenuIds:
		var result: Dictionary = await session.apply_menu(option_id)
		if bool(result["ok"]):
			UiFeedback.haptic(table._right, "confirm")
		elif str(result["message"]) != "":
			table.set_status(str(result["message"]))
			UiFeedback.haptic(table._right, "error")
		_update_options()
		return
	var active_feature = tools.get(table.active_tool)
	if active_feature != null and option_id != "apply" and active_feature.handle_option(self, option_id):
		_update_options()
		schedule_preview()
		return
	if session != null and (option_id.begins_with("lm_") or option_id.begins_with("cm_") or option_id.begins_with("rm_")):
		session.set_method({"l": "line", "c": "circle", "r": "rectangle"}[option_id[0]], option_id.substr(3))
		_refresh_view()
		_update_options()
		table.set_status(_method_hint())
		return
	match option_id:
		"sides_down":
			if session != null:
				session.polygon_sides = maxi(3, session.polygon_sides - 1)
		"sides_up":
			if session != null:
				session.polygon_sides = mini(24, session.polygon_sides + 1)
		"finish_line":
			if session != null:
				session.finish_chain()
		"finish_spline":
			if session != null:
				await session.finish_spline()
		"offset_dist":
			type_option("offset_dist", "Offset distance (mm)")
		"offset_flip":
			options["offset_flip"] = not bool(options["offset_flip"])
		"apply":
			await apply_feature()
	_update_options()


func type_option(key: String, title: String) -> void:
	table.open_keyboard("%.2f" % float(options[key]), func(text: String) -> void: option_typed(key, text), {"title": title})


func option_typed(key: String, text: String) -> void:
	if TextOptions.NUMBERS.has(key):
		await _text_number_typed(key, text, _selected_text())
		return
	var cleaned := text.strip_edges()
	if NONNEGATIVE_OPTIONS.has(key):
		if not cleaned.is_valid_float() or cleaned.to_float() < 0.0:
			table.set_status("Enter a number, zero or more.")
			UiFeedback.haptic(table._right, "error")
			return
		options[key] = cleaned.to_float()
		_update_options()
		schedule_preview()
		return
	if SIGNED_OPTIONS.has(key):
		if not cleaned.is_valid_float():
			table.set_status("Enter a number (negative goes the other way).")
			UiFeedback.haptic(table._right, "error")
			return
		if key == "g_helix" and absf(cleaned.to_float()) >= 90.0:
			table.set_status("A helix angle has to be under 90 degrees.")
			UiFeedback.haptic(table._right, "error")
			return
		options[key] = cleaned.to_float()
		_update_options()
		schedule_preview()
		return
	if not cleaned.is_valid_float() or cleaned.to_float() <= 0.0:
		table.set_status("Enter a number bigger than zero.")
		UiFeedback.haptic(table._right, "error")
		return
	if key in ["g_teeth", "r_teeth", "b_teeth", "g_mate", "b_mate"] and not is_equal_approx(cleaned.to_float(), roundf(cleaned.to_float())):
		table.set_status("Enter a whole number of teeth.")
		UiFeedback.haptic(table._right, "error")
		return
	if key == "b_cone" and cleaned.to_float() > 90.0:
		table.set_status("A pitch cone angle can't be more than 90 degrees.")
		UiFeedback.haptic(table._right, "error")
		return
	if key == "ch_angle" and cleaned.to_float() >= 90.0:
		table.set_status("A chamfer angle has to be less than 90 degrees.")
		UiFeedback.haptic(table._right, "error")
		return
	if key == "ext_angle" and cleaned.to_float() >= 90.0:
		table.set_status("A draft angle has to be less than 90 degrees.")
		UiFeedback.haptic(table._right, "error")
		return
	if (key == "angle" or key == "pat_angle") and cleaned.to_float() > 360.0:
		table.set_status("An angle can't be more than 360 degrees.")
		UiFeedback.haptic(table._right, "error")
		return
	options[key] = cleaned.to_float()
	_update_options()
	schedule_preview()


# --- Text: the Text tool's settings, and a placed text picked in Select -------------------------------------------

func _selected_text() -> String:
	## The one text the Select tool has picked, or "" (two things picked, or a label, is not one text).
	if session == null or table == null or table.active_tool != SELECT_TOOL or session.selection.size() != 1 or not session.annotations.is_empty():
		return ""
	var picked: Dictionary = session.selection[0]
	return str(picked["id"]) if str(picked["kind"]) == "text" and session.texts.has(str(picked["id"])) else ""


func _new_text_values() -> Dictionary:
	var values := text_style.duplicate()
	values["content"] = session.text_content if session != null else ""
	return values


func _text_panel(values: Dictionary) -> Array:
	var server := _server_name()
	if api != null and _fonts_server != server:
		_load_text_fonts.call_deferred() # not from inside the list being built
	var fonts: Array = text_fonts if _fonts_server == server else []
	return TextOptions.font_list(values, fonts) if _font_list_open and not fonts.is_empty() else TextOptions.options(values, fonts)


func _server_name() -> String:
	return str(api.get("backend_url")) if api != null else ""


func _load_text_fonts() -> void:
	## The backend's fonts, asked once for each server. A failed question is asked again the next time the Text options are shown.
	var server := _server_name()
	if api == null or _fonts_server == server or _fonts_asking == server:
		return
	_fonts_asking = server
	var r: Dictionary = await _call(HTTPClient.METHOD_GET, "/sketch/text-fonts", null)
	if _fonts_asking == server:
		_fonts_asking = null
	if server != _server_name():
		return # another server's answer
	if not r["ok"] or not (r["json"] is Array):
		table.set_status("Couldn't get the fonts: %s" % str(r["error"]))
		return
	text_fonts = r["json"]
	_fonts_server = server
	_update_options()


func _on_text_option(option_id: String) -> void:
	var target := _selected_text()
	var values: Dictionary = session.texts[target] if target != "" else _new_text_values()
	if option_id == "text_font":
		_font_list_open = true
	elif option_id == "text_font_back":
		_font_list_open = false
	elif option_id == "text_edit":
		_type_text_content(target)
	elif TextOptions.NUMBERS.has(option_id):
		var shown := BuildTree.number(float(values[TextOptions.NUMBERS[option_id]["field"]]))
		var asked_of: RefCounted = session
		table.open_keyboard(shown, func(text: String) -> void:
			if text != shown and session == asked_of: # OK on the untouched value changes nothing (it may be rounded)
				_text_number_typed(option_id, text, target), {"title": str(TextOptions.NUMBERS[option_id]["title"])})
	else:
		var changes := TextOptions.change_for(option_id, values, text_fonts)
		if option_id.begins_with("font:"):
			_font_list_open = false
		await _change_text(target, changes)
	_update_options()


func _type_text_content(target: String) -> void:
	## The words, on the full keyboard. A text of several lines (the flat app makes them; this keyboard has no line break) is shown with " / "
	## between them, and only typing replaces it.
	if session == null:
		return
	var asked_of: RefCounted = session
	var content: String = session.texts[target]["content"] if target != "" else session.text_content
	var shown := content.replace("\n", " / ")
	var title := "Text to place" if target == "" else "Change the text"
	if content.contains("\n"):
		title += " (typing replaces its lines with one)"
	table.open_keyboard(shown, func(text: String) -> void:
		if text == shown or session != asked_of:
			return
		if text.strip_edges() == "" and target != "":
			table.set_status("A text can't be empty. Delete takes it away.")
			UiFeedback.haptic(table._right, "error")
			return
		_change_text(target, {"content": text.strip_edges()}), {"mode": "full", "title": title})


func _text_number_typed(option_id: String, text: String, target: String) -> void:
	var read := TextOptions.typed(option_id, text)
	if not read["ok"]:
		table.set_status(str(read["message"]))
		UiFeedback.haptic(table._right, "error")
		return
	await _change_text(target, read["change"])


func _change_text(target: String, changes: Dictionary) -> void:
	## `target` "" is the text still to be placed; else the placed one of that id.
	if changes.is_empty():
		return
	if target == "":
		if changes.has("content") and session != null:
			session.text_content = changes["content"]
			changes = changes.duplicate()
			changes.erase("content")
		text_style.merge(changes, true)
		_sync_text_settings()
	elif session != null:
		if session.busy:
			table.set_status(BUSY_NOTE)
			UiFeedback.haptic(table._right, "error")
			return
		var result: Dictionary = await session.change_text(target, changes)
		if result["ok"]:
			UiFeedback.haptic(table._right, "confirm")
		elif str(result["message"]) != "":
			table.set_status(str(result["message"]))
			UiFeedback.haptic(table._right, "error")
		sync_undo_redo()
	_update_options()


# --- Edges (Fillet / Chamfer) -----------------------------------------------------------------

func _toggle_face() -> void:
	if _hover_face.is_empty() or str(_hover_face.get("kind", "")) != "face":
		return
	for i in faces.size():
		if faces[i]["key"] == _hover_face["key"]:
			faces.remove_at(i)
			_refresh_lit()
			_update_options()
			schedule_preview()
			return
	if not faces.is_empty() and str(faces[0]["body_id"]) != str(_hover_face["body_id"]):
		table.set_status("A shell opens faces of ONE body. Clear to start again on another.")
		UiFeedback.haptic(table._right, "error")
		return
	if not fixing.is_empty():
		var cap: int = (fixing["paths"] as Array).size()
		if faces.size() >= cap:
			faces.clear() # one replacement per flagged reference: a new pick replaces the last one when all are chosen
		faces.append(_hover_face.duplicate())
		highlight.set_set(table.table_copy, faces)
		table.set_status("Picked %d of %d. %s" % [faces.size(), cap, "Apply fix when it is the right one." if faces.size() == cap else "Pick the next."])
		_update_options()
		schedule_preview()
		return
	faces.append(_hover_face.duplicate())
	_refresh_lit()
	table.set_status("%d face(s) will be opened. Set the wall thickness, then Apply." % faces.size())
	_update_options()
	schedule_preview()


func _refresh_lit() -> void:
	## Lights what is picked together (a tool may hold several kinds: bodies and curves, or edges and vertices).
	var guide_lit: Array = guide_draft.duplicate()
	for i in guides.size():
		if i != _guide_at: # (that one is the draft)
			guide_lit.append_array(guides[i])
	highlight.set_set(table.table_copy, bodies + curve_picks.filter(func(c): return not c.has("origin_axis")) + edges + vertices + faces + guide_lit + _held_lines()) # (an Origin axis has no mesh to light: origin_axes.gd lights it)
	_light_origin_axes()


func _held_lines() -> Array:
	## The line of a 3D sketch that the active tool holds as its direction or axis (feature_tool.gd held_line): lit with what is picked.
	var feature_tool = tools.get(table.active_tool)
	var line: Dictionary = AsPicks3D.line_of(feature_tool.held_line(self), table.build.features) if feature_tool != null and table.build != null else {}
	return [line] if line.has("points") else []


func _light_origin_axes() -> void:
	if origin_axes != null and is_instance_valid(origin_axes):
		var origin_items: Array = []
		for c in curve_picks:
			if c.has("origin_axis"):
				origin_items.append(str(c["origin_axis"]))
		if revolve_axis.begins_with(ORIGIN_AXIS_PREFIX):
			origin_items.append(revolve_axis.trim_prefix(ORIGIN_AXIS_PREFIX))
		origin_axes.set_chosen(origin_items)


func set_pick_mode(mode: String) -> void:
	## A tool that picks more than one kind of thing (Pattern: a body, then a line) switches what the laser picks without forgetting what was picked.
	## "bodies" | "curves" | "plane" (the reference planes and flat faces, for a tool that wants_plane_pick).
	match mode:
		"bodies":
			if state in PICK_FROM_STATES:
				set_state("pick_bodies")
		"curves":
			if state in PICK_FROM_STATES:
				set_state("pick_curves")
				if sketch_picks == null or not is_instance_valid(sketch_picks) or (sketch_picks.curves.is_empty() and not _sketch_picks_loading):
					await _load_sketch_picks()
		"plane":
			if state in PICK_FROM_STATES:
				set_state("pick_plane")
		"vertices":
			if state in PICK_FROM_STATES:
				set_state("pick_vertices")
		"edges":
			if state in PICK_FROM_STATES:
				set_state("pick_edges")
	_refresh_lit()


func _sketches_to_pick_from() -> Array:
	## The rows whose sketches the laser may pick lines from. A direction ("along") can't be a sketch that comes after the edited feature: the backend refuses it.
	## Nor can a line of such a 3D sketch.
	var rows: Array = table.build.features
	var at: int = -1 if editing.is_empty() else table.build.index_of(str(editing["id"]))
	if at < 0:
		return rows
	return rows.slice(0, at) + ([] if picks.kind == "along" else rows.slice(at).filter(func(row: Dictionary) -> bool: return row.get("type") != AsPicks3D.TYPE))


func _load_sketch_picks() -> void:
	var opening := activating_edit # (read before anything is waited for)
	if sketch_picks != null and is_instance_valid(sketch_picks):
		sketch_picks.queue_free() # (one still being filled stops there: this function does not go on for it)
	sketch_picks = SketchPicks.new()
	sketch_picks.with_3d = true
	table.table_copy.add_child(sketch_picks)
	_sketch_picks_loading = true
	var own: String = seed_sketch_id() if editing.is_empty() else str((editing["original"] as Dictionary).get("sketch_feature_id", "")) # the tool's own profile is not offered
	var count: int = await sketch_picks.load_sketches(Callable(self, "_call"), part_id, _sketches_to_pick_from(), Callable(self, "_plane_for_row"), own)
	_sketch_picks_loading = false
	if state == "pick_curves" and not opening: # (an Edit has said what it is)
		table.set_status("Aim at a line or curve of an earlier sketch and pull the trigger (%d to pick from)." % count if count > 0 else "There is no finished sketch with lines to pick from yet.")
	_update_options()


static func _is_gone(picked: Dictionary) -> bool:
	## A line that its 3D sketch does not have any more (as_picks.gd line_of).
	return picked.has("in_3d") and not picked.has("points")


func _toggle_curve() -> void:
	var one_line: bool = tools.has(table.active_tool) and tools[table.active_tool].takes_line()
	if one_line and not _hover_face.is_empty(): # (a line or an edge: one takes the other's place)
		if str(_hover_face["kind"]) == "edge":
			curve_picks.clear()
			_toggle_edge()
			tools[table.active_tool].on_pick(self, "line")
			return
		edges.clear()
	if _hover_face.is_empty() or str(_hover_face.get("kind", "")) != "curve":
		return
	if _guide_return != "":
		_toggle_guide_curve()
		return
	if _hover_face.has("in_3d") and table.active_tool == "loft":
		_not_taken_3d() # (a section: only a guide can be one)
		return
	for i in curve_picks.size():
		if curve_picks[i]["key"] == _hover_face["key"] or curve_picks[i]["key"] == "section:%s" % str(_hover_face.get("sketch_feature_id", "")): # (an edited Loft's sections are loaded whole)
			curve_picks.remove_at(i)
			_refresh_lit()
			_update_options()
			schedule_preview()
			return
	var gone := curve_picks.find_custom(_is_gone)
	if gone >= 0:
		curve_picks.remove_at(gone) # (its line is not in the 3D sketch any more: this one takes its place)
		curve_picks.insert(gone, _hover_face.duplicate())
	else:
		curve_picks.append(_hover_face.duplicate())
	if curve_limit > 0 and curve_picks.size() > curve_limit:
		curve_picks.pop_front()
	_refresh_lit()
	table.set_status("%d curve(s) picked." % curve_picks.size())
	if one_line:
		tools[table.active_tool].on_pick(self, "line")
	_update_options()
	schedule_preview()


func _toggle_body() -> void:
	if _hover_face.is_empty() or str(_hover_face.get("kind", "")) != "body":
		return
	for i in bodies.size():
		if bodies[i]["key"] == _hover_face["key"]:
			bodies.remove_at(i)
			_refresh_lit()
			_update_options()
			schedule_preview()
			return
	bodies.append(_hover_face.duplicate())
	if body_limit > 0 and bodies.size() > body_limit:
		bodies.pop_front()
	_refresh_lit()
	table.set_status("%d bod%s picked." % [bodies.size(), "y" if bodies.size() == 1 else "ies"])
	_update_options()
	schedule_preview()


func _toggle_edge() -> void:
	if _hover_face.is_empty() or str(_hover_face.get("kind", "")) != "edge":
		return
	for i in edges.size():
		if edges[i]["key"] == _hover_face["key"]:
			edges.remove_at(i)
			_refresh_lit()
			_update_options()
			schedule_preview()
			return
	if not fixing.is_empty():
		var cap: int = (fixing["paths"] as Array).size()
		if edges.size() >= cap:
			edges.clear()
		edges.append(_hover_face.duplicate())
		highlight.set_set(table.table_copy, edges)
		table.set_status("Picked %d of %d. %s" % [edges.size(), cap, "Apply fix when it is the right one." if edges.size() == cap else "Pick the next."])
		_update_options()
		schedule_preview()
		return
	edges.append(_hover_face.duplicate())
	if edge_limit > 0 and edges.size() > edge_limit:
		edges.pop_front()
	_refresh_lit()
	var feature_tool = tools.get(table.active_tool)
	if feature_tool != null:
		feature_tool.on_pick(self, "edge")
	table.set_status("%d edge(s) picked. Set the size, then Apply." % edges.size())
	_update_options()
	schedule_preview()


# --- Fixing a flagged feature (Build row > Fix) -------------------------------------------------

func begin_fix(feature_id: String) -> void:
	## A fillet, chamfer, shell, mirror or create-plane whose reference the backend flagged lost / moved is mended by picking its replacement. The edges and
	## faces a feature names are numbered on the part AS IT SAW IT (every feature before it built, itself and everything after left out), so the table's copy is
	## shown that way (the Build tree's roll back, to the row before) and the laser picks on it: edges for a fillet / chamfer, faces for a shell / mirror / plane.
	## Apply fix PATCHes the feature with the new reference (the backend re-measures it and the flag clears) and rolls forward; Cancel changes nothing.
	var build = table.build
	var f: Dictionary = build.row(feature_id)
	var target: Dictionary = BuildTree.fix_target(f)
	if target.is_empty() or api == null or table.table_copy == null or sketch_3d_blocks("fix a reference"):
		return
	var at: int = build.index_of(feature_id)
	if at < 1:
		table.set_status("That feature is the first thing built, so there is nothing before it to pick from.")
		return
	if not build.view_filters_ok:
		table.set_status("This backend can't show the part as it was before that feature, so the replacement can't be picked here.")
		return
	if session != null:
		table.set_status("Finish the sketch first (Done), then fix the reference.")
		return
	var state_before := state
	table.manager.deactivate()
	build.rollback_to = str(build.features[at - 1].get("id", ""))
	await refresh_view()
	fixing = {"feature_id": feature_id, "type": str(target["type"]), "kind": str(target["kind"]), "paths": target["paths"], "state_before": state_before}
	edges.clear()
	faces.clear()
	highlight.set_set(table.table_copy, [])
	set_state("pick_edges" if str(target["kind"]) == "edge" else "pick_faces")
	var noun: String = "edge" if str(target["kind"]) == "edge" else "face"
	table.set_status("%s: the part is shown as it was before %s. Aim at the replacement %s%s and pull the trigger, then Apply fix." % [
		build.names[at], build.names[at], noun, "s, one for each flagged reference" if (target["paths"] as Array).size() > 1 else ""])
	build.changed.emit()
	_update_options()


func _finish_fix() -> void:
	if fixing.is_empty() or api == null:
		return
	var build = table.build
	var f: Dictionary = build.row(str(fixing["feature_id"]))
	var picked: Array = edges if str(fixing["kind"]) == "edge" else faces
	var payload: Dictionary = BuildTree.fix_payload(f, fixing["paths"], picked)
	if payload.is_empty():
		table.set_status("Pick a replacement for each flagged reference first.")
		UiFeedback.haptic(table._right, "error")
		return
	table.set_status("Working...")
	var result: Dictionary = await features.update_feature(part_id, str(fixing["type"]), str(fixing["feature_id"]), payload)
	if not result["ok"]:
		table.set_status("Couldn't use that: %s" % str(result["error"]))
		UiFeedback.haptic(table._right, "error")
		return # still fixing: pick another
	await _end_fix("")
	var refreshed: bool = await refresh_geometry()
	table.notify_edited(part_id, _edited_nodes)
	await build.reload()
	UiFeedback.haptic(table._right, "confirm")
	table.set_status("Reference fixed." if refreshed else "Fixed, but the new shape couldn't be fetched.")


func _end_fix(message: String) -> void:
	## Back from fix mode: the part rolled forward again and the laser as it was. (No undo entry: the old reference was lost, so putting it back would fail.)
	if fixing.is_empty():
		return
	var before: String = str(fixing["state_before"])
	fixing = {}
	edges.clear()
	faces.clear()
	if highlight != null:
		highlight.set_set(table.table_copy, [])
	table.build.rollback_to = ""
	await refresh_view()
	set_state(before if before in ["pick_plane", "idle"] else "pick_plane")
	table.build.relight() # (refresh_view leaves the lit faces alone while the fix is picking)
	if message != "":
		table.set_status(message)
	table.build.changed.emit()
	_update_options()


# --- Applying a feature ---------------------------------------------------------------------

func body_ids() -> Array:
	## The part's body ids, one each.
	var seen := {}
	if table.table_copy != null and table.table_copy.has_meta("body_ids"):
		for id in table.table_copy.get_meta("body_ids"):
			seen[str(id)] = true
	return seen.keys()


func extrude_targets() -> Array:
	## Which bodies an extrude combines with. A boss fuses into the body you sketched on (or the part's only body) unless
	## "New body" is on; a cut cuts the body you sketched on, or all of them.
	var all := body_ids()
	var boss := bool(options["boss"])
	if not editing.is_empty() and editing["original"].get("target_body_ids") is Array:
		var was: Dictionary = editing["original"]
		if boss == (str(was.get("mode", was.get("extrude_type", "boss"))) != "cut"):
			return (was["target_body_ids"] as Array).duplicate() # an edit keeps the bodies it was made for (the part's only body may be the feature's own)
	if boss and bool(options["new_body"]):
		return []
	if session == null and (seed_sketch != "" or not seed_sketches.is_empty()):
		# a sketch picked in the viewport: the targets are the bodies picked with Targets (none, one or many); none fuses nothing (a new body) and cuts everything
		var picked: Array = bodies.map(func(b): return str(b["body_id"])).filter(func(id): return all.has(id))
		if not picked.is_empty():
			return picked
		return [] if boss else all
	if not chosen_face.is_empty():
		return [str(chosen_face["body_id"])]
	if boss:
		return all if all.size() == 1 else []
	return all


func extrude_distances() -> Array:
	## [start, end] along the sketch normal. A boss grows along it (out of a face); a cut goes the other way (into the part).
	var depth := float(options["depth"])
	if bool(options["ext_sym"]):
		return [-depth * 0.5, depth * 0.5] # both sides of the sketch plane, so Boss / Cut / Flip make no difference to the span
	var sign := 1.0 if bool(options["boss"]) else -1.0
	if bool(options["flip"]):
		sign = -sign
	return [0.0, depth * sign]


# --- Preview before Apply ---------------------------------------------------------------------------

func schedule_preview() -> void:
	## Something the active tool shows changed (a setting, a pick): refresh the translucent result. One request at a time; changes that come
	## while one is running are folded into one more run afterwards.
	if not preview_enabled or api == null or table == null or table.table_copy == null:
		return
	if _preview_running:
		_preview_again = true
		return
	_preview_running = true
	while true:
		_preview_again = false
		await _run_preview()
		if not _preview_again:
			break
	_preview_running = false


func _run_preview() -> void:
	var feature_tool = tools.get(table.active_tool)
	if feature_tool == null or not fixing.is_empty() or feature_tool.preview_mode() == "none" or table.build.is_rolled_back_any() or part_id == "" or picks.hides_preview():
		await cancel_preview()
		return
	if not editing.is_empty() and feature_tool.preview_mode() == "eager":
		return # editing a feature that exists: nothing is created for a preview, Apply changes it
	await feature_tool.preview_aux(self)
	var req: Dictionary = feature_tool.request(self)
	if not bool(req["ok"]):
		await cancel_preview() # nothing valid to show (yet): what an earlier preview made goes
		return
	var tool_id := str(table.active_tool)
	var mesh: Mesh = null
	if feature_tool.preview_mode() == "coarse":
		var coarse: Dictionary = await _call(HTTPClient.METHOD_POST, "/document/parts/%s/%s?quality=%s" % [part_id, feature_tool.preview_route(), str(FeaturePreview.QUALITY)], req["body"])
		if not coarse["ok"] or not (coarse["json"] is Array):
			preview.clear()
			table.set_status("No preview: %s" % PartFeatures._plain(str(coarse["error"])))
			return
		mesh = FeaturePreview.mesh_from_bodies(coarse["json"])
	else:
		if preview_feature_id == "":
			var made: Dictionary = await features.post(part_id, req)
			if not made["ok"]:
				preview.clear()
				table.set_status("No preview: %s" % str(made["error"]))
				return
			preview_feature_id = str(made["id"])
		else:
			var patched: Dictionary = await features.update_feature(part_id, tool_id, preview_feature_id, feature_tool.patch_body(req))
			if not patched["ok"]:
				table.set_status("No preview: %s" % str(patched["error"]))
				return
		var fetched: Dictionary = await api.fetch_bytes(glb_path(view_is_filtered(), FeaturePreview.QUALITY))
		if not fetched["ok"] or fetched["bytes"].is_empty():
			return
		var parsed: Dictionary = table._main.mesh_from_glb(fetched["bytes"])
		mesh = parsed["mesh"] if parsed["ok"] else null
	if table.active_tool != tool_id or table.table_copy == null or picks.hides_preview():
		await cancel_preview() # the tool changed, or a direction pick began, while it was being fetched
		return
	if not preview.show(table.table_copy, mesh) and preview.skipped_over_budget:
		table.set_status("The preview is too heavy to draw here (%d triangles over the %d limit). Apply to see the result." % [FeaturePreview.triangle_count(mesh) - FeaturePreview.MAX_TRIANGLES, FeaturePreview.MAX_TRIANGLES])


func begin_tool_edit(feature_id: String) -> void:
	## The Build row's Edit for a feature with several settings: its own tool opens with the feature's settings (and picks) loaded, changes are shown
	## as the tool shows them, Apply PATCHes the feature (one step on Undo), changing tool leaves it as it was.
	var row: Dictionary = table.build.row(feature_id)
	var feature_tool = FeatureTools.for_type(str(row.get("type", "")))
	if sketch_3d_blocks("edit a feature"):
		return
	if row.is_empty() or feature_tool == null or not feature_tool.edits_in_tool() or not feature_tool.edits_row(row) or session != null:
		if session != null:
			table.set_status("Finish the open sketch first (Done), then edit a feature.")
		return
	if table.build.is_rolled_back_any():
		table.set_status("The part is rolled back. Roll forward in the Build tree before editing.")
		return
	feature_tool = tools.get(feature_tool.id, feature_tool) # the editor's own: some tools (Spring, the gears, Boolean) hold their picks themselves
	_clear_editing()
	table.manager.deactivate() # whatever tool was on (this one too) puts its picks, seed and preview away first
	seed_sketch = ""
	editing = {"id": feature_id, "type": feature_tool.id, "original": row.duplicate(true)}
	activating_edit = true
	table.manager.activate(feature_tool.id)
	activating_edit = false
	feature_tool.load_from_row(self, row)
	table.build.edit_begun(feature_id)
	if (curve_picks + guides.reduce(func(all: Array, g: Array) -> Array: return all + g, []) + _held_lines()).any(func(c: Dictionary) -> bool: return c.has("in_3d")):
		_refresh_lit()
	_update_options()
	schedule_preview()
	var how := "Pull on sketch lines to change what is picked, or change the options, then Apply." if state == "pick_curves" else "Change what you want, then Apply."
	if (curve_picks + guides.reduce(func(all: Array, g: Array) -> Array: return all + g, []) + [AsPicks3D.line_of(feature_tool.held_line(self), table.build.features)]).any(_is_gone):
		var press: String = "Mend guide" if feature_tool.id == "loft" else feature_tool.line_button(self) if state != "pick_curves" else ""
		how = "A line it used is not in the 3D sketch any more. %s another one in its place, then Apply." % ("Pick" if press == "" else "Press %s and pick" % press)
	table.set_status("Editing %s. %s" % [table.build.names[table.build.index_of(feature_id)], how])
	if feature_tool.id in ["extrude", "sweep"]:
		await load_server_features()
		await picks.read_profile()


func _clear_editing() -> void:
	## No feature is open for editing any more: its seed sketches go back to how they were.
	editing = {}
	if table != null and table.build != null:
		table.build.edit_ended()


func _apply_edit(feature_tool, req: Dictionary) -> void:
	if not bool(req["ok"]):
		table.set_status("Couldn't do that: %s" % str(req["error"]))
		UiFeedback.haptic(table._right, "error")
		return
	var body: Dictionary = feature_tool.patch_body(req)
	var edit := editing
	var result: Dictionary = await features.update_feature(part_id, str(edit["type"]), str(edit["id"]), body)
	if not result["ok"]:
		table.set_status("Couldn't change it: %s" % str(result["error"]))
		UiFeedback.haptic(table._right, "error")
		return
	feature_stack.append({"kind": "edit", "id": edit["id"], "type": edit["type"], "payload": feature_tool.row_payload(edit["original"]), "redo_payload": body})
	redo_stack.clear()
	_clear_editing()
	preview.clear()
	var refreshed: bool = await refresh_geometry()
	await table.build.reload()
	table.notify_edited(part_id, _edited_nodes)
	clear_picks()
	reset_feature_picks()
	table.manager.deactivate()
	UiFeedback.haptic(table._right, "confirm")
	table.set_status(_with_warnings("Changed." if refreshed else "Changed, but the new shape couldn't be fetched.", result))
	sync_undo_redo()


static func _with_warnings(text: String, result: Dictionary) -> String:
	## The backend's non-blocking notes on what it built (a loft guide bent to meet a section) go after the status text.
	var warnings: Array = result.get("warnings", []) as Array
	return text if warnings.is_empty() else "%s %s" % [text, " ".join(warnings.map(func(w): return BuildTree.warning_text(str(w))))]


func cancel_preview() -> void:
	## Takes the preview away: the overlay goes, and a feature an eager preview made is deleted (it is the part's last feature).
	preview.clear()
	if preview_feature_id == "":
		return
	var id := preview_feature_id
	preview_feature_id = ""
	if api != null and part_id != "":
		await features.delete_feature(part_id, id)


func apply_feature() -> void:
	if table.table_copy == null or api == null:
		return
	await picks.end() # (an Edit's end pick shows the part rolled back: put it back first)
	if table.build.is_rolled_back_any():
		table.set_status("The part is rolled back. Roll forward in the Build tree before adding to it.")
		UiFeedback.haptic(table._right, "error")
		return
	_preview_again = false
	while _preview_running: # a preview still in flight would make its feature after this one: let it finish (Apply then adopts it)
		await get_tree().process_frame
	var tool: String = table.active_tool
	var result: Dictionary
	table.set_status("Working...")
	var feature_tool = tools.get(tool)
	if feature_tool == null:
		return
	var req: Dictionary = feature_tool.request(self)
	if not editing.is_empty():
		await _apply_edit(feature_tool, req)
		return
	if preview_feature_id != "" and bool(req["ok"]):
		var patched: Dictionary = await features.update_feature(part_id, tool, preview_feature_id, feature_tool.patch_body(req))
		result = {"ok": patched["ok"], "id": preview_feature_id, "error": patched["error"], "warnings": patched.get("warnings", [])}
		if patched["ok"]:
			preview_feature_id = "" # the feature the preview made is the real one now
	else:
		if preview_feature_id != "":
			await cancel_preview()
		result = await features.post(part_id, req)
	preview.clear()
	if not result["ok"]:
		table.set_status("Couldn't do that: %s" % str(result["error"]))
		UiFeedback.haptic(table._right, "error")
		return
	feature_stack.append(str(result["id"]))
	created_requests[str(result["id"])] = {"type": tool, "route": req["route"], "body": req["body"]}
	redo_stack.clear() # a new action: what was taken back can't be put back any more
	var refreshed: bool = await refresh_geometry()
	if feature_tool.reload_build_after():
		await table.build.reload()
	await table.build.note_applied(str(result["id"])) # the sketches it consumed hide (a failed Apply returned above: nothing changes)
	if feature_tool.finishes_sketch() and session != null:
		end_sketch()
	var seeded := state == "pick_sketch" or seed_sketch != "" or not seed_sketches.is_empty()
	if seeded:
		seed_sketch = "" # the sketch(es) were the seed of this feature: ready for the next
		seed_sketches.clear()
		revolve_axis = ""
		revolve_axis_sketch = ""
		highlight.set_set(table.table_copy, [])
	clear_picks()
	reset_feature_picks()
	if seeded and session == null and tool in ["extrude", "revolve", "sweep", "loft"]:
		start_sketch_pick() # a coroutine, not waited for: back to offering the visible sketches for the next one
	UiFeedback.haptic(table._right, "confirm")
	table.set_status(_with_warnings(feature_tool.done_text() if refreshed else "Done, but the new shape couldn't be fetched.", result))
	table.notify_edited(part_id, _edited_nodes)
	_update_options()


func _sync_text_settings() -> void:
	if session != null:
		session.text_style = text_style.duplicate()


func _plane_name(spec: Dictionary) -> String:
	if spec.has("fixed"):
		return "%s plane" % str(spec["fixed"])
	if spec.has("plane_feature_id"):
		return table.build.name_of_feature(str(spec["plane_feature_id"]))
	return "a face"


func selection_summary() -> Array:
	## What the active tool has picked so far, one line per kind, for the Properties panel's "Selected" list.
	if sketch3d.is_open():
		return sketch3d.summary()
	if frame.is_open():
		return frame.summary()
	var lines: Array = []
	if session != null and not session.selection.is_empty() and table.active_tool == SELECT_TOOL:
		var counts := {}
		for e in session.selection:
			var kind := str(e.get("kind", "")).replace("_", " ")
			counts[kind] = int(counts.get(kind, 0)) + 1
		var named: Array = []
		for kind in counts:
			named.append("%d %s%s" % [counts[kind], kind, "" if counts[kind] == 1 else "s"])
		lines.append("Sketch: %s (options below)" % ", ".join(named))
	if session != null and not session.annotations.is_empty() and table.active_tool == SELECT_TOOL:
		var dims: int = session.annotations.filter(func(a) -> bool: return str(a["kind"]) == "dimension").size()
		var cons: int = session.annotations.size() - dims
		lines.append("Sketch labels: %s (options below)" % ", ".join(PackedStringArray(([("%d dimension%s" % [dims, "" if dims == 1 else "s"])] if dims > 0 else []) + ([("%d constraint%s" % [cons, "" if cons == 1 else "s"])] if cons > 0 else []))))
	if session != null and table.active_tool in ["extrude", "revolve", "sweep", "loft"]:
		lines.append("Open sketch: %s" % ("closed shape ready" if session.profile_ok() else ("open line, as a thin wall" if _open_chain_usable() and session.open_chain_ok() else "no closed shape yet")))
	if not seed_sketches.is_empty():
		lines.append("Sections: %s" % ", ".join(seed_sketches.map(func(id): return table.build.name_of_feature(str(id)))))
	if seed_sketch != "" and session == null:
		lines.append("%s: %s ready" % [table.build.name_of_feature(seed_sketch), "open line" if seed_open_chain() else "closed shape"] if state == "pick_sketch" else "Profile: %s" % table.build.name_of_feature(seed_sketch))
		if table.active_tool == "revolve":
			lines.append("Axis: %s" % (("the %s axis of the Origin, set" % revolve_axis.trim_prefix(ORIGIN_AXIS_PREFIX).to_upper() if revolve_axis.begins_with(ORIGIN_AXIS_PREFIX) else "%s, set" % (AsPicks3D.IN_WORDS if revolve_axis.begins_with(PartFeatures.AXIS_3D) else "a sketch line")) if revolve_axis != "" else "not picked yet"))
	if seed_tool_active() and bool(picks.current().get("ignored", false)):
		lines.append("The open line in this sketch is not used")
	if table.active_tool == "extrude" and not bool(options["ext_draft"]) and (seed_open_chain() or bool(options["ext_thin"]) or str(options.get("ext_end", "distance")) != "distance" or not (options.get("ext_along", {}) as Dictionary).is_empty()):
		lines.append("Draft: not with Thin wall, a direction, Through all or Up to face")
	if not edges.is_empty():
		lines.append("Edges: %d" % edges.size())
	if not vertices.is_empty():
		lines.append("Corners: %d" % vertices.size())
	if not plane_base.is_empty() and table.active_tool == "create_plane":
		lines.append("Plane: %s" % ("%s, %s" % [_plane_name(plane_base), _plane_name(plane_base2)] if not plane_base2.is_empty() else _plane_name(plane_base)))
	if not faces.is_empty():
		lines.append("Faces: %d" % faces.size())
	if not bodies.is_empty():
		lines.append(("Targets: %d" if seed_tool_active() and session == null else "Bodies: %d") % bodies.size())
	if not curve_picks.is_empty():
		var names: Array = []
		var origin_names: Array = []
		for c in curve_picks:
			if c.has("origin_axis"):
				origin_names.append(str(c["origin_axis"]).to_upper())
				continue
			var info: Dictionary = {}
			if sketch_picks != null and is_instance_valid(sketch_picks):
				info = sketch_picks.sketches.get(str(c.get("sketch_feature_id", "")), {})
			var label := str(info.get("name", "sketch"))
			if not names.has(label):
				names.append(label)
		if not names.is_empty():
			lines.append("Sketch lines: %d (%s)" % [curve_picks.size() - origin_names.size(), ", ".join(names)])
		if not origin_names.is_empty():
			lines.append("Origin axes: %s" % ", ".join(origin_names))
	return lines


func clear_picks() -> void:
	## Forgets the picked edges, faces and bodies (a feature tool's Clear).
	edges.clear()
	vertices.clear()
	faces.clear()
	bodies.clear()
	curve_picks.clear()
	seed_sketches.clear()
	guides.clear()
	guide_draft.clear()
	_guide_return = ""
	_guide_at = -1
	if highlight != null and table.table_copy != null:
		highlight.set_set(table.table_copy, [])


func start_curve_picks(limit := 0) -> void:
	## A tool that works on lines of earlier sketches was chosen (Loft, Sweep, Pattern): the finished sketches' curves are read and drawn on the
	## part, and the laser picks them. `limit` 0 = any number.
	curve_limit = limit
	if not state in PICK_FROM_STATES or table.table_copy == null or api == null:
		return
	clear_picks()
	set_state("pick_curves")
	await _load_sketch_picks()


func _plane_for_row(row: Dictionary) -> Dictionary:
	## The frame of a finished sketch (a Build row) in the part's frame: the backend's resolved frame when the row has one (a flipped, turned or
	## edge-aligned sketch included), else the plane with its origin moved (an older backend, which cannot place a flipped or turned sketch: {}).
	if SketchMath.has_frame(row):
		return SketchMath.with_frame({}, row)
	var described: Dictionary = await _call(HTTPClient.METHOD_GET, "/sketch/sketches/%s" % str(row["sketch_id"]), null)
	if not described["ok"] or not (described["json"] is Dictionary):
		return {}
	var info: Dictionary = described["json"]
	if bool(info.get("flip", false)) or int(info.get("rotation_quarter_turns", 0)) != 0:
		return {}
	if info.get("plane") is String:
		return SketchMath.with_frame(SketchMath.fixed_basis(str(info["plane"])), row)
	if row.get("plane_feature_id") != null:
		return SketchMath.with_frame(SketchMath.basis_from_plane_response(table.build.row(str(row["plane_feature_id"]))), row)
	return {}


func axis_refs() -> Array:
	## O5b: the picked curves as AxisRefs for a tool that takes an axis or a direction (Pattern): an Origin axis is {fixed_axis}, a sketch line {sketch_line_ref},
	## a line of a 3D sketch {sketch_3d_ref}.
	return curve_picks.map(func(c): return {"fixed_axis": str(c["origin_axis"])} if c.has("origin_axis") else AsPicks3D.axis_ref(c) if c.has("in_3d") else {"sketch_line_ref": curve_refs_of([c])[0]})


func curve_refs_of(list: Array) -> Array:
	return list.map(func(c): return (c["ref"] as Dictionary).duplicate(true) if c.has("ref") else sketch_picks.entity_ref(c) if sketch_picks != null and is_instance_valid(sketch_picks) else {"sketch_id": c["sketch_id"], "entity_type": c["entity_type"], "entity_id": c["entity_id"]})


func curve_refs() -> Array:
	return curve_picks.map(func(c): return (c["ref"] as Dictionary).duplicate(true) if c.has("ref") else sketch_picks.entity_ref(c) if sketch_picks != null and is_instance_valid(sketch_picks) else {"sketch_id": c["sketch_id"], "entity_type": c["entity_type"], "entity_id": c["entity_id"]})


func start_body_picks(limit := 0) -> void:
	## A tool that works on whole bodies was chosen: the laser lights and picks a body.
	body_limit = limit
	if state in PICK_FROM_STATES:
		clear_picks()
		set_state("pick_bodies")


func body_refs() -> Array:
	return bodies.map(func(b): return str(b["body_id"]))


func start_face_picks() -> void:
	## Shell / Move Face / Delete Face were chosen: pick faces of one body.
	if state in PICK_FROM_STATES:
		clear_picks()
		set_state("pick_faces")


func face_refs() -> Array:
	return faces.map(func(f): return PartFeatures.face_ref(str(f["body_id"]), int(f["index"])))


func start_edge_picks() -> void:
	## Fillet / Chamfer were chosen: pick edges on the part.
	if state in PICK_FROM_STATES:
		clear_picks()
		set_state("pick_edges")


func edge_refs() -> Array:
	return edges.map(func(e): return PartFeatures.edge_ref(str(e["body_id"]), int(e["index"])))


func glb_path(filtered: bool, quality := 0.5) -> String:
	## The part's own assembly-mesh.glb; `filtered` adds the Build tree's Hide / Show and rollback sets (DIDSA-CAD, 2026-10-03).
	var path := "/document/parts/%s/assembly-mesh.glb?quality=%s" % [part_id, str(quality)]
	if filtered:
		for id in table.build.mesh_hidden_ids():
			path += "&hidden_feature_ids=%s" % str(id).uri_encode()
		for id in left_out():
			path += "&rollback_excluded_feature_ids=%s" % str(id).uri_encode()
	else:
		path += "&include_hidden_bodies=true" # the whole part, its hidden bodies named (hidden_bodies.gd takes them out of what is drawn)
	return path


func whole_glb_path(pid: String) -> String:
	## The part with nothing left out (its hidden bodies named), and what is drawn on it: what the world and the rooms show.
	var main = table._main
	return "/document/parts/%s/assembly-mesh.glb?quality=%s&include_hidden_bodies=true&include_sketches=true" % [pid, str(main.quality)] + ("&tier=%s" % main.tier if main.tier != "" else "")


func rolled_back_glb_path() -> String:
	## The part as it is rolled back, with what is hidden left in: a hidden body's see-through picture (table_ghost.gd) is taken from it.
	var path := glb_path(false)
	for id in table.build.rollback_excluded():
		path += "&rollback_excluded_feature_ids=%s" % str(id).uri_encode()
	return path


func at_rest() -> bool:
	## No sketch and no tool (some tools pick in state pick_plane): what is lit on the part is the selection, not a tool's picks.
	return session == null and str(table.active_tool) == "" and state in ["idle", "pick_plane"]


func view_is_filtered() -> bool:
	return not table.build.mesh_hidden_ids().is_empty() or not table.build.rollback_excluded().is_empty() or frame.editing()


func hide_in_world(pid: String, seated: MeshInstance3D, shown: Array) -> void:
	## Hide / Show of a body is the part's, not only the table's: every copy of it in the arena follows (the table's copy: refresh_view()). `pid`, `seated`: the part and
	## its node when the user pressed it (either may have left the table since; null = freed). `shown`: the features just shown again.
	var nodes := await arena_nodes_of(pid)
	if seated != null and is_instance_valid(seated) and not nodes.has(seated):
		nodes.append(seated)
	table._main.hide_bodies_of(nodes, table._main.hidden_feature_ids(), shown)


func sketch_changed() -> void:
	## A sketch is not what the world shows any more, whether or not the part is rebuilt after it.
	_rest_version += 1
	if is_instance_valid(table.seated):
		table.seated.remove_meta("new_part")


func sketch_is_changed() -> bool:
	## Whether something was done in the open 2D sketch. (A 3D sketch knows itself.)
	return session != null and session.revision > _opened_revision


func part_with_new_sketches() -> String:
	## The part on the table, if something was drawn on it that the parts in the world do not show yet; "" if not.
	var new_ones: bool = session != null or sketch3d.is_open() or frame.is_open() or _rest_version != _world_version
	return part_id if new_ones else ""


func show_sketches_in_world(pid: String, node: Variant = null) -> void:
	## Reads what is drawn on the part `pid` and shows it on every copy of it in the world and in the rooms (main.show_sketches). `node`: the one that was on the table.
	if api == null or pid == "" or not server_has("glb.sketches"):
		return
	var fetched: Dictionary = await api.fetch_bytes(whole_glb_path(pid))
	if not is_instance_valid(table):
		return
	if not fetched["ok"]:
		table.set_status("Couldn't read what is drawn on the part: %s" % str(fetched["error"]))
		return
	table._main.show_sketches(await _copies_with(pid, node), fetched["bytes"])
	_say_unseen(node)


func show_part_in_world(pid: String, node: Variant = null, quiet := false) -> void:
	## The same for a part that has left the table, with the bodies made from what was drawn.
	## `quiet`: the table is saying something that matters more than that this could not be read.
	if api == null or pid == "":
		return
	var fetched: Dictionary = await api.fetch_bytes(whole_glb_path(pid))
	if not is_instance_valid(table):
		return
	if not fetched["ok"]:
		if not quiet:
			table.set_status("Couldn't read the part again: %s" % str(fetched["error"]))
		return
	await _put_shape(pid, node, fetched["bytes"], true)
	if not quiet:
		_say_unseen(node)


func _say_unseen(node: Variant) -> void:
	if is_instance_valid(node) and table.seated != node and node.get_meta("blank", false) and WorldSketches.of_part(node) == null:
		table.set_status("%s is kept, but nothing of it shows in the arena: it has only points or construction lines. Its row is in the Assembly Tree." % node.name)


func _copies_with(pid: String, node: Variant) -> Array:
	## Every arena node of the part, and `node` in any case.
	var nodes := await arena_nodes_of(pid)
	if is_instance_valid(node) and not nodes.has(node):
		nodes.append(node)
	return nodes.filter(func(n: Variant) -> bool: return is_instance_valid(n)) # (one may have gone while the lists were read)


func refresh_view() -> bool:
	## false: the picture couldn't be fetched (the status says why).
	## The Build tree hid, showed, rolled back or rolled forward something: the table's COPY is shown (or no longer) with that
	## applied. The arena's real part is not touched. With nothing hidden or rolled back the copy goes back to the whole part.
	if api == null or table.table_copy == null:
		return false
	_view_asks += 1
	if not view_is_filtered():
		table.sync_copy_from_seated()
	else:
		var mine := _view_asks
		var fetched: Dictionary = await api.fetch_bytes(glb_path(true))
		if mine != _view_asks: # the copy has been given something newer, or is about to be: that one says whether it is shown
			while _view_shown[0] != _view_asks:
				await _view_settled
			return _view_shown[1]
		if not fetched["ok"] or table.table_copy == null:
			table.set_status("Couldn't update the picture: %s" % str(fetched["error"]))
			_settle_view(false)
			return false
		table.show_filtered_view(fetched["bytes"])
	if highlight != null and table.table_copy != null:
		highlight.invalidate(table.table_copy)
	edges.clear()
	faces.clear()
	bodies.clear()
	table.build.relight()
	view_changed.emit()
	_settle_view(true)
	return true


func _settle_view(shown: bool) -> void:
	_view_shown = [_view_asks, shown]
	_view_settled.emit()


func forget_features(ids: Array) -> void:
	## Features were deleted behind the editor's back (the Build tree's cascade): Undo must not try to take them back again.
	feature_stack = feature_stack.filter(func(entry) -> bool:
		var entry_id: String = str(entry["id"]) if entry is Dictionary else str(entry)
		return not ids.has(entry_id))
	sketch3d.dropped(ids)
	frame.dropped(ids)
	if session != null and ids.has(session.feature_id):
		end_sketch() # the sketch it was drawing on is gone
	sync_undo_redo()


func refresh_geometry() -> bool:
	## Fetches the part's new mesh and puts it on the table AND on every arena instance of the part. If it leaves the table meanwhile the arena still gets it (then: false).
	if api == null or table.table_copy == null:
		return false
	var version := _rest_version
	var pid := part_id
	var node: Variant = table.seated
	var copy: int = table.table_copy.get_instance_id()
	var fetched: Dictionary = await api.fetch_bytes(whole_glb_path(pid))
	if not fetched["ok"] or not is_instance_valid(table):
		return false
	var left: bool = table.table_copy == null or table.table_copy.get_instance_id() != copy
	if not await _put_shape(pid, node, fetched["bytes"], left) or table.seated != node or part_id != pid:
		return false
	if _rest_version == version + 1:
		_world_version = _rest_version # (nothing was drawn meanwhile: the world has it all)
	return true


func _put_shape(pid: String, node: Variant, glb: PackedByteArray, left := false) -> bool:
	## The part `pid` as it is now, on every arena node of it (`node`: the one it was asked for), and on the table if it is there. `left`: it was asked for because the part
	## left the table; then, and if it has left since, back on the table or not, a part whose bodies are the same is only given its sketches, and one that changed has its
	## mates to do again.
	var nodes := await _copies_with(pid, node)
	left = left or table.seated != node or part_id != pid
	if left and _have_shape(nodes, glb):
		return table._main.show_sketches(nodes, glb) > 0
	# Which face does each mate of the assembly name on this part? Recorded BEFORE the new mesh goes in: after an edit the backend's face
	# indices are renumbered, and a mate can end up joining different faces without any error (mate_health.gd).
	var captured: Array = []
	var mates_tool = table._mates_tool
	if mates_tool != null and table._main.current_root_part_id() != "":
		await mates_tool.refresh_mates(table._main.current_root_part_id())
		table.prune_mate_baseline(mates_tool.mates) # N1c: the listing after the edit says which references the backend followed, held or lost: those are not ours to judge
		nodes = nodes.filter(func(n: Variant) -> bool: return is_instance_valid(n))
		captured = MateHealth.capture(nodes, mates_tool.mates)
		table.add_mate_baseline(captured)
	_edited_nodes = nodes
	var on_table: bool = table.table_copy != null and nodes.has(table.seated)
	var was_blank: bool = table.is_blank()
	var size_before: Vector3 = table.part_box().size
	if table._main.swap_part_mesh(nodes, glb) == 0:
		return false
	table.update_mate_drift()
	if left or not on_table:
		for one in nodes:
			DirtyMates.mark(one)
		table._main.mark_dirty()
		table.part_edited.emit(pid)
		if is_instance_valid(node) and table.seated != node:
			table.part_put_down(node) # (it was put down before this was known)
	if not on_table:
		for one in nodes:
			if one.get_meta("blank", false):
				table._main.stand_in_lines(one) # (no placeholder box in the world)
		return true
	_view_asks += 1
	table.sync_copy_from_seated()
	if was_blank != table.is_blank() or not table.part_box().size.is_equal_approx(size_before):
		_rebuild_markers() # the part changed size (or a new part got its first feature, or lost it): the plane squares were sized to the old shape
	if view_is_filtered():
		await refresh_view() # the table's copy shows the part with the Build tree's hidden / rolled-back features applied
	else:
		_settle_view(true)
	if highlight != null:
		highlight.invalidate(table.table_copy)
	edges.clear()
	faces.clear()
	bodies.clear()
	geometry_changed.emit()
	return true


func _have_shape(nodes: Array, glb: PackedByteArray) -> bool:
	## Whether the bodies of the part in this glb, hidden ones too, are the ones all these nodes have, with the same numbers for their faces and edges.
	var parsed: Dictionary = table._main.mesh_from_glb(glb)
	if not parsed["ok"]:
		return false
	var now: Dictionary = HiddenBodies.whole_in(parsed["mesh"], parsed["metas"])
	var checked := {} # (the copies of a part share one mesh)
	for node: MeshInstance3D in nodes:
		var before: Dictionary = {"mesh": null} if node.get_meta("blank", false) else HiddenBodies.whole_of(node)
		if not checked.has(before["mesh"]):
			checked[before["mesh"]] = true
			if not _same_shape(before, now):
				return false
	return true


static func _same_shape(before: Dictionary, now: Dictionary) -> bool:
	if before["mesh"] == null or now["mesh"] == null:
		return before["mesh"] == now["mesh"]
	var were: PackedVector3Array = before["mesh"].get_faces()
	var are: PackedVector3Array = now["mesh"].get_faces()
	if were.size() != are.size() or before["topology"] != now["topology"]:
		return false
	if were != are: # (paint puts the same triangles in another order)
		were.sort()
		are.sort()
	return were == are


func _rebuild_markers() -> void:
	## The three plane squares, sized to the part as it is now (they were built for the placeholder box of a new part).
	if markers == null or not is_instance_valid(markers):
		return
	var was_picking: bool = markers.picking
	var chosen_before: String = markers.chosen
	markers.queue_free()
	var copy: MeshInstance3D = table.table_copy
	var aabb: AABB = table.part_box()
	markers = PlaneMarkers.new()
	markers.name = "PlaneMarkers"
	copy.add_child(markers)
	markers.setup(aabb.size.length() * 1.25, aabb.get_center(), table.fit_scale)
	if origin_axes != null and is_instance_valid(origin_axes):
		origin_axes.queue_free()
	origin_axes = OriginAxes.new()
	origin_axes.name = "OriginAxes"
	copy.add_child(origin_axes)
	origin_axes.setup(aabb.size.length() * 0.75, table.fit_scale)
	markers.set_markers_visible(was_picking)
	if chosen_before != "":
		markers.set_chosen(chosen_before)
	sync_plane_markers()


func end_sketch() -> void:
	## The sketch is spent (extruded): back to choosing a plane.
	cancel_preview()
	repick_point = ""
	_repick_queue.clear()
	point_drag.cancel()
	point_drag.wait_all()
	_label_hold = {}
	session = null
	clip.end()
	if view != null and is_instance_valid(view):
		view.queue_free()
	view = null
	table.sight.sync() # (a part larger than the table goes from one cut to the other without a frame in between)
	chosen_face = {}
	chosen_plane = ""
	_sheet_vertices.clear()
	if markers != null:
		markers.set_chosen("")
		markers.set_markers_visible(true)
	if highlight != null:
		highlight.set_picks([])
	sync_undo_redo()
	_sync_deck()
	set_state("pick_plane" if state != "pick_plane" else state)
	revolve_axis = ""
	revolve_axis_sketch = ""
	if table.active_tool in ["extrude", "revolve"]:
		table.manager.deactivate()
	_say_pick_plane()


# --- Undo -------------------------------------------------------------------------------------

func sync_undo_redo() -> void:
	table.ui.set_undo_enabled(can_undo())
	table.ui.set_redo_enabled(can_redo())


func can_undo() -> bool:
	if sketch3d.is_open():
		return sketch3d.session.can_undo()
	if frame.is_open():
		return frame.run.can_undo()
	return (session != null and session.can_undo()) or not feature_stack.is_empty()


func can_redo() -> bool:
	if sketch3d.is_open():
		return sketch3d.session.can_redo()
	if frame.is_open():
		return frame.run.can_redo()
	return not redo_stack.is_empty()


func undo() -> void:
	if sketch3d.is_open():
		sketch3d.undo()
		return
	if frame.is_open():
		frame.run.undo()
		return
	if session != null and session.can_undo():
		await session.undo()
		sync_undo_redo()
		return
	if feature_stack.is_empty() or api == null:
		return
	var entry = feature_stack.pop_back()
	var result: Dictionary
	if entry is Dictionary:
		result = await features.update_feature(part_id, str(entry["type"]), str(entry["id"]), await _undo_payload(entry))
	else:
		result = await features.delete_feature(part_id, str(entry))
	if not result["ok"]:
		feature_stack.append(entry)
		table.set_status("Couldn't take that back: %s" % str(result["error"]))
		return
	if entry is Dictionary:
		if entry.has("redo_payload"):
			redo_stack.append({"kind": "edit", "entry": entry})
	elif created_requests.has(str(entry)):
		var made: Dictionary = created_requests[str(entry)]
		redo_stack.append({"kind": "create", "type": made["type"], "route": made["route"], "body": made["body"], "was": str(entry)})
		created_requests.erase(str(entry))
	if not entry is Dictionary:
		await table.build.note_removed(str(entry)) # a sketch only that feature had hidden comes back
	await refresh_geometry()
	table.notify_edited(part_id, _edited_nodes)
	sync_undo_redo()
	table.set_status(_with_warnings("Put the old value back.", result) if entry is Dictionary else "Took the last feature back.")


func _undo_payload(entry: Dictionary) -> Dictionary:
	## The old values of an edit. Those of an Extrude or Sweep the backend could no longer build are refused by a plain PATCH (it builds first), so a backend
	## that lists `extrude.restore` is told to save them as they were; an older one gets the plain PATCH.
	if not str(entry["type"]) in ["extrude", "sweep"]:
		return entry["payload"]
	await load_server_features()
	if not server_has("extrude.restore"):
		return entry["payload"]
	var out: Dictionary = (entry["payload"] as Dictionary).duplicate()
	out["restore"] = true
	return out


static func _renamed(value: Variant, old: String, new: String) -> Variant:
	## A copy of a request or an entry with one feature's id in place of another, wherever it is named.
	if value is Dictionary:
		var out := {}
		for key in value:
			out[key] = _renamed(value[key], old, new)
		return out
	if value is Array:
		return value.map(func(one: Variant) -> Variant: return _renamed(one, old, new))
	if value is String and (value == old or value.begins_with(old + "#")): # ("<feature>#1": one of the several bodies it made)
		return new + value.substr(old.length())
	return value


func redo() -> void:
	## Puts back what Undo took back (features and Build-tree edits only; a sketch step is not redone). A feature is made again from the request it
	## was made with and gets a new id, which is put in place of the old one in all that is still to be done again (Undo is last-in first-out: nothing else names it).
	if sketch3d.is_open():
		sketch3d.redo()
		return
	if frame.is_open():
		frame.run.redo()
		return
	if redo_stack.is_empty() or api == null or table.table_copy == null:
		return
	if table.build.is_rolled_back_any():
		table.set_status("The part is rolled back. Roll forward in the Build tree before doing it again.")
		return
	var entry: Dictionary = redo_stack.pop_back()
	var result: Dictionary
	if str(entry["kind"]) == "create":
		result = await features.post(part_id, {"ok": true, "error": "", "route": entry["route"], "body": entry["body"]})
		if result["ok"]:
			feature_stack.append(str(result["id"]))
			created_requests[str(result["id"])] = {"type": entry["type"], "route": entry["route"], "body": entry["body"]}
			for i in redo_stack.size(): # what was changed on it after it was made is put back on the new one, and what was made from it is made from the new one
				redo_stack[i] = _renamed(redo_stack[i], str(entry["was"]), str(result["id"]))
			if redo_stack.any(func(e: Dictionary) -> bool: return str(e.get("type", e.get("entry", {}).get("type", ""))) == "fabrication"):
				redo_stack = FrameState.members_renamed(redo_stack, entry["body"], str(entry["was"]), str(result["id"]))
			await table.build.note_applied(str(result["id"])) # made again: the sketches it consumes hide again
	else:
		var edit: Dictionary = entry["entry"]
		result = await features.update_feature(part_id, str(edit["type"]), str(edit["id"]), edit["redo_payload"])
		if result["ok"]:
			feature_stack.append(edit)
	if not result["ok"]:
		redo_stack.append(entry)
		table.set_status("Couldn't do that again: %s" % str(result["error"]))
		UiFeedback.haptic(table._right, "error")
		return
	await refresh_geometry()
	table.notify_edited(part_id, _edited_nodes)
	sync_undo_redo()
	UiFeedback.haptic(table._right, "confirm")
	table.set_status("Did it again." if str(entry["kind"]) == "create" else "Put the new value back.")
