extends RefCounted
## The picks Extrude and Sweep make beside their sketch: the face or plane an Extrude stops at ("end"), the edge, line or axis it runs along ("along") and
## which of a sketch's profiles are used ("profiles"). They share one editor state, `pick_extrude`, entered from the tool's own button and left by
## pressing it again, so none of them fights the sketch pick or the Targets pick: whatever the laser was doing comes back afterwards. Also the
## profile answer of the tool's sketch (how many profiles, one open chain, an open line left out), read from the backend.

const SketchPicks := preload("res://scripts/design_table/sketch_picks.gd")
const TopologyPick := preload("res://scripts/topology_pick.gd")
const PartFeatures := preload("res://scripts/design_table/part_features.gd")
const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")

const STATE := "pick_extrude"

var ed
var kind := "" ## "end" | "along" | "profiles" while picking, else ""
var info := {} ## {sketch_id, loops, open_chain, ignored} of the last profile answer read
var profile_node: Node3D = null ## sketch_picks.gd holding the tool's own sketch, while its profiles are picked
var _back := "" ## the editor state to go back to
var _rolled := false ## an Edit's end or direction pick shows the part as it was before the feature
var _roll := 0 ## counts rollback fetches: an answer for one already left is put right
var _loading := false ## the rolled-back shape is on its way: the faces on the table are not the ones to number yet
var _shape_ok := true ## false: the part can't be shown as it was before the feature, so no face can be the end and no edge the direction
var _retry := false ## ...because a fetch failed: the button tries again instead of leaving the pick
var _bar := "" ## where the rollback bar stood when the direction pick's shape was taken
var _shape_mesh: Mesh = null ## ...and the mesh on the table then, the one edges are numbered on (null: none are)
var _stale := false ## a refetch without the preview failed: the picture up may still have it
var _markers_were := false
var _hover_point := Vector3.ZERO ## where the laser is on the hovered face or plane, in the part's frame (mm)


func _init(editor) -> void:
	ed = editor


func ready() -> bool:
	## A pull means something: a pick is running and what it picks from is on the table.
	return kind != "" and not _loading


func edges_offered() -> bool:
	## The direction pick takes the part's edges too, while the part on the table is numbered as the server numbers it for this Extrude.
	return ed.state == STATE and kind == "along" and _shape_ok and not _loading and _as_numbered()


func _as_numbered() -> bool:
	## The Build tree's Roll back / Roll forward work during a pick: an edge is taken only on the mesh the pick began with, with the bar where it was
	## (the bar moves before the new mesh is in).
	return _shape_mesh != null and ed.table.table_copy.mesh == _shape_mesh and ed.table.build.rollback_to == _bar


func hides_preview() -> bool:
	## The server numbers a direction's edge on the part without this Extrude: no preview of it while one is aimed at.
	return ed.state == STATE and kind == "along"


# --- The sketch -------------------------------------------------------------

func sketch_row() -> Dictionary:
	## The sketch the tool works on, as {id (its feature), sketch_id}: an edited feature's own, else the open one, else the picked one.
	if not ed.editing.is_empty():
		var made_from := str(ed.editing.get("original", {}).get("sketch_feature_id", ""))
		return ed.table.build.row(made_from) if ed.table.build != null else {}
	if ed.session != null:
		return {"id": ed.session.feature_id, "sketch_id": ed.session.sketch_id}
	if ed.seed_sketch == "" or ed.table.build == null:
		return {}
	return ed.table.build.row(ed.seed_sketch)


func current() -> Dictionary:
	## The profile answer, only while it is of the tool's sketch.
	return info if str(info.get("sketch_id", "")) == str(sketch_row().get("sketch_id", "")) else {}


func profile_count() -> int:
	return (current().get("loops", []) as Array).size()


func read_profile() -> void:
	var sketch_id := str(sketch_row().get("sketch_id", ""))
	if sketch_id == "":
		info = {}
		return
	var r: Dictionary = await ed._call(HTTPClient.METHOD_GET, "/sketch/sketches/%s/profile" % sketch_id, null)
	if not r["ok"] or not (r["json"] is Dictionary):
		return
	var json: Dictionary = r["json"]
	var loops: Array = json.get("loops", []) if json.get("loops") is Array else []
	if loops.is_empty() and json.get("profile") is Dictionary:
		loops = [json["profile"]]
	info = {"sketch_id": sketch_id, "loops": loops, "open_chain": bool(json.get("open_chain", false)), "ignored": bool(json.get("open_chain_ignored", false))}
	ed._update_options() # (no preview from here: the request does not change with the answer, and one started during an Apply would be left in the part)


# --- Which profiles ----------------------------------------------------------

func _profile_key() -> String:
	return "sw_profiles" if str(ed.table.active_tool) == "sweep" else "ext_profiles"


static func _ids_of(loop: Dictionary) -> Array:
	## Every entity of a profile: its outer loop's and its holes'.
	var ids: Array = (loop.get("line_ids", []) as Array).duplicate()
	for inner in loop.get("inner_loops", []):
		ids.append_array(_ids_of(inner))
	return ids


func chosen() -> Array:
	## The indices of the profiles the refs name ([] = all of them).
	var out: Array = []
	var loops: Array = current().get("loops", [])
	for ref in ed.options.get(_profile_key(), []):
		for i in loops.size():
			if _ids_of(loops[i]).has(str(ref["entity_id"])) and not out.has(i):
				out.append(i)
	return out


func _toggle_profile(curve: Dictionary) -> void:
	var loops: Array = current().get("loops", [])
	var at := -1
	for i in loops.size():
		if _ids_of(loops[i]).has(str(curve["entity_id"])):
			at = i
	if at < 0:
		ed.table.set_status("That line is not part of a closed profile.")
		UiFeedback.haptic(ed.table._right, "error")
		return
	# the backend's anchor has to name the OUTER loop: a pull on a hole's edge picks the profile around it
	var anchor := {}
	for c in profile_node.curves:
		if (loops[at].get("line_ids", []) as Array).has(str(c["entity_id"])):
			anchor = profile_node.entity_ref(c)
			break
	if anchor.is_empty():
		return
	var key := _profile_key()
	var picked := chosen()
	var refs: Array = (ed.options.get(key, []) as Array).duplicate(true)
	if picked.has(at):
		refs = refs.filter(func(r): return not _ids_of(loops[at]).has(str(r["entity_id"])))
	else:
		refs.append(anchor)
	ed.options[key] = refs
	if chosen().size() >= loops.size():
		ed.options[key] = [] # all of them is the default
	_light_profiles()
	var n := chosen().size()
	ed.table.set_status("All profiles are used." if n == 0 else "%d of %d profiles used." % [n, loops.size()])
	ed._update_options()
	ed.schedule_preview()


func _light_profiles() -> void:
	var picked := chosen()
	var loops: Array = current().get("loops", [])
	var ids: Array = []
	for i in loops.size():
		if picked.is_empty() or picked.has(i):
			ids.append_array(_ids_of(loops[i]))
	ed.highlight.set_set(ed.table.table_copy, profile_node.curves.filter(func(c): return ids.has(str(c["entity_id"]))))


func _load_profile_curves() -> void:
	var node: Node3D = SketchPicks.new()
	node.name = "ProfilePicks"
	ed.table.table_copy.add_child(node)
	if ed.session != null and ed.editing.is_empty():
		node.load_session(ed.session, ed.session.plane)
	else:
		await node.load_sketches(Callable(ed, "_call"), ed.part_id, [sketch_row()], Callable(ed, "_plane_for_row"))
	if kind != "profiles" or profile_node != null:
		node.queue_free() # called off (or asked again) while it was being read
		return
	profile_node = node
	await read_profile()
	if kind == "profiles":
		_light_profiles()


# --- Entering and leaving ----------------------------------------------------

func start(what: String) -> void:
	## The tool's button: starts the pick, or ends it when that pick is running.
	if ed.state == STATE:
		var same := kind == what and not _retry # (after a failed fetch the button tries again)
		await end()
		if same:
			return
	if not (ed.state in ed.PICK_FROM_STATES or ed.state == "idle") or ed.table.table_copy == null:
		return
	_back = ed.state
	kind = what
	_shape_ok = true
	_retry = false
	_shape_mesh = null
	ed.set_state(STATE)
	match what:
		"end":
			if ed.markers != null:
				_markers_were = ed.markers.picking
				ed.markers.set_not_offered(_later_planes())
				ed.markers.set_markers_visible(true)
			ed.table.set_status("Aim at the face or plane to stop at and pull the trigger (the picked one again lets it go).")
			if not ed.editing.is_empty():
				await _roll_back()
		"along":
			ed.table.set_status("Aim at a straight edge, a line of a finished sketch, or an axis of the Origin, and pull the trigger to run along it.")
			if ed.editing.is_empty():
				await _drop_preview()
			else:
				await _roll_back()
			if kind != "along":
				return # left while the part was being fetched
			if _shape_ok:
				_take_shape()
			await ed._load_sketch_picks()
			if kind != "along" and ed.state != "pick_curves" and ed.sketch_picks != null and is_instance_valid(ed.sketch_picks):
				ed.sketch_picks.clear() # the pick was left while the lines were being read
		"profiles":
			ed.table.set_status("Pull the trigger on a line of each profile to use; all are used until you pick.")
			await _load_profile_curves()
	ed._update_options()


func _take_shape() -> void:
	## The mesh on the table is the part without this Extrude, unless the Build tree has it rolled back some other way.
	var build = ed.table.build
	var as_wanted: bool = build.rollback_to == _bar if _rolled else not build.is_rolled_back_any()
	if not as_wanted:
		ed.table.set_status("The part is rolled back or the bar has moved, so no edge is offered: pick a line or an axis, or roll forward and press Direction off and on.")
		return
	_bar = build.rollback_to
	_shape_mesh = ed.table.table_copy.mesh


func end() -> void:
	## Back to what the laser was doing.
	if ed.state != STATE:
		return
	var back := _back if _back != "" else "pick_plane"
	var was := kind
	await close()
	if ed.state != STATE:
		return
	ed.set_state(back)
	if back == "pick_curves":
		await ed.set_pick_mode("curves")
	elif back == "pick_sketch":
		ed._show_sketch_pick()
		ed._relight_seed()
	ed._update_options()
	if was == "along":
		ed.schedule_preview() # the one put away for the pick comes back


func close() -> void:
	## Puts away what the pick showed (also run by the editor when the state is changed from under it). Safe to call twice.
	var what := kind
	kind = ""
	_loading = false
	if what == "":
		return
	if profile_node != null and is_instance_valid(profile_node):
		profile_node.queue_free()
	profile_node = null
	if what == "along" and ed.sketch_picks != null and is_instance_valid(ed.sketch_picks):
		ed.sketch_picks.clear()
	if what == "end" and ed.markers != null:
		ed.markers.set_hover("")
		ed.markers.set_not_offered([])
		ed.markers.set_markers_visible(_markers_were)
	if ed.table.table_copy != null and ed.highlight != null: # (none while the part is being lifted off the table)
		ed.highlight.set_set(ed.table.table_copy, [])
		ed.highlight.set_hover_entity(ed.table._right, ed.table.table_copy, {})
	if ed.origin_axes != null and is_instance_valid(ed.origin_axes):
		ed.origin_axes.set_hover("")
	if _rolled:
		_rolled = false
		ed.table.build.rollback_to = ""
		await ed.refresh_view()


func _later_planes() -> Array:
	## The marker keys of the planes made after the edited feature: the backend refuses them as its end (each feature only uses what is above it).
	var build = ed.table.build
	var at: int = build.index_of(str(ed.editing.get("id", ""))) if build != null and not ed.editing.is_empty() else -1
	if at < 0:
		return []
	return build.features.slice(at).filter(func(f): return str(f.get("type", "")) == "create_plane").map(func(f): return "plane:%s" % str(f["id"]))


func _drop_preview() -> void:
	## A new feature's preview goes while the part's edges are aimed at: the see-through shape over them, and the feature it made on the server.
	if not _stale and not ed._preview_running and ed.preview_feature_id == "":
		return
	_loading = true
	while ed._preview_running: # one still in flight would make its feature after this: it sees the pick and takes it back itself
		await ed.get_tree().process_frame
	if kind != "along":
		return # left meanwhile: the preview is wanted again (or another tool has made its own)
	await ed.cancel_preview()
	if _stale or ed.view_is_filtered(): # (a filtered picture fetched meanwhile has the previewed feature in it)
		var targets: Array = ed.bodies.duplicate()
		var shown: bool = await ed.refresh_view()
		ed.bodies.assign(targets)
		_stale = not shown
		if not shown and kind == "along": # the picture up may still have the preview in it
			_shape_ok = false
			_retry = true
			ed.table.set_status("Couldn't show the part without the preview: pick a line or an axis, or press Direction again to retry.")
	if kind == "along":
		_loading = false


func _roll_back() -> void:
	## An edit's end face or direction edge is numbered on the part as it was before the feature (the Build tree's rollback, as Fix does it).
	var what := kind
	var instead := "pick a plane" if what == "end" else "pick a line or an axis"
	var build = ed.table.build
	var at: int = build.index_of(str(ed.editing.get("id", "")))
	if at < 1 or not build.view_filters_ok:
		_shape_ok = false
		ed.table.set_status("This backend can't show the part as it was before the feature: %s (%s can't be picked while editing)." % [instead, "a face" if what == "end" else "an edge"])
		return
	build.rollback_to = str(build.features[at - 1].get("id", ""))
	_bar = build.rollback_to
	_rolled = true
	_loading = true
	_roll += 1
	var mine := _roll
	var shown: bool = await ed.refresh_view()
	if mine != _roll or kind != what:
		if build.rollback_to == "":
			await ed.refresh_view() # left while it was on its way: this older answer must not stay up
		return
	_loading = false
	if not shown: # the faces up are the whole part's, numbered differently: planes only
		_shape_ok = false
		_retry = true
		_rolled = false
		build.rollback_to = ""
		ed.table.set_status("Couldn't show the part as it was before the feature: %s, or press %s again to retry." % [instead, "Face" if what == "end" else "Direction"])


# --- The laser ----------------------------------------------------------------

func hover(origin: Vector3, dir: Vector3) -> void:
	if _loading:
		ed._hover_face = {}
		ed._hover_plane = ""
		return
	match kind:
		"end":
			ed._hover_pick_plane(origin, dir)
			if not ed._hover_face.is_empty() and not _shape_ok:
				ed._hover_face = {}
			var copy: Node3D = ed.table.table_copy
			var hit: Dictionary = ed._copy_ray(origin, dir)
			if not hit.is_empty() and not ed._hover_face.is_empty():
				_hover_point = copy.global_transform.affine_inverse() * (origin + dir * float(hit["distance"]))
			elif ed._hover_plane != "" and ed.markers != null:
				var inverse: Transform3D = copy.global_transform.affine_inverse()
				var on_plane: Dictionary = ed.markers.intersect(inverse * origin, inverse.basis * dir)
				_hover_point = on_plane.get("point", Vector3.ZERO)
		"along":
			ed._hover_curves(origin, dir)
		"profiles":
			ed._hover_face = {}
			if profile_node == null:
				return
			var found: Dictionary = profile_node.nearest(origin, dir, ed.CURVE_REACH)
			if found.is_empty():
				ed.highlight.set_hover_entity(ed.table._right, ed.table.table_copy, {})
				return
			ed.hovering = ed._claim(float(found["distance"]))
			ed._hover_face = found if ed.hovering else {}
			ed.highlight.set_hover_entity(ed.table._right, ed.table.table_copy, ed._hover_face)


func pick() -> void:
	if _loading:
		return
	match kind:
		"end":
			await _pick_end()
		"along":
			await _pick_along()
		"profiles":
			if not ed._hover_face.is_empty() and profile_node != null:
				_toggle_profile(ed._hover_face)


func _pick_end() -> void:
	var ref := {}
	if str(ed._hover_plane).begins_with("plane:"):
		ref = {"plane_feature_id": str(ed._hover_plane).substr(6)}
	elif ed._hover_plane != "":
		ref = {"fixed_plane": str(ed._hover_plane)}
	elif str(ed._hover_face.get("kind", "")) == "face":
		ref = {"face_ref": PartFeatures.face_ref(str(ed._hover_face["body_id"]), int(ed._hover_face["index"]))}
	else:
		return
	if ed.options.get("ext_end_ref", {}) == ref:
		ed.options["ext_end_ref"] = {}
		ed.table.set_status("End let go. Pick the face or plane to stop at.")
		ed._update_options()
		ed.schedule_preview()
		return
	ed.options["ext_end_ref"] = ref
	var side := await _side_of(_hover_point)
	if side != "":
		ed.options["ext_side"] = side
	await end()
	ed.table.set_status("It stops at the picked %s. Flip if it looks the wrong way." % ("face" if ref.has("face_ref") else "plane"))
	ed.schedule_preview()


func _side_of(point: Vector3) -> String:
	## Which side of the sketch plane the picked face or plane is on, "" when it can't be told.
	var plane: Dictionary = {}
	if ed.session != null and ed.editing.is_empty():
		plane = ed.session.plane
	elif not sketch_row().is_empty():
		plane = await ed._plane_for_row(sketch_row())
	if plane.is_empty():
		return ""
	var distance: float = (point - (plane["origin"] as Vector3)).dot(plane["n"] as Vector3)
	if absf(distance) < 0.01:
		return ""
	return "positive" if distance > 0.0 else "negative"


func _pick_along() -> void:
	var found := str(ed._hover_face.get("kind", ""))
	if not (found == "curve" or (found == "edge" and edges_offered())):
		return
	var ref := {}
	if found == "edge":
		if not str(TopologyPick.axis_kind(ed.table.table_copy, ed._hover_face)) in ["line", ""]: # (no kinds, an older backend: it has the last word)
			ed.table.set_status("That edge is curved. The direction has to be a straight edge, line or Origin axis.")
			UiFeedback.haptic(ed.table._right, "error")
			return
		ref = {"edge_ref": PartFeatures.edge_ref(str(ed._hover_face["body_id"]), int(ed._hover_face["index"]))}
	elif ed._hover_face.has("origin_axis"):
		ref = {"fixed_axis": str(ed._hover_face["origin_axis"])}
	elif ed._hover_face.has("in_3d"):
		ref = ed.AsPicks3D.axis_ref(ed._hover_face)
	elif str(ed._hover_face.get("entity_type", "")) == "line":
		ref = {"sketch_line_ref": ed.sketch_picks.entity_ref(ed._hover_face)}
	else:
		ed.table.set_status("The direction has to be a straight edge, line or Origin axis.")
		UiFeedback.haptic(ed.table._right, "error")
		return
	ed.options["ext_along"] = ref
	await end()
	var picked := "%s axis" % str(ref["fixed_axis"]).to_upper() if ref.has("fixed_axis") else ("edge" if ref.has("edge_ref") else "line")
	ed.table.set_status("It runs along the picked %s." % picked) # (end() has asked for the preview)
