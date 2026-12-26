extends RefCounted
## An open 3D sketch and the part it stands on: what of the bodies it can follow (part_shapes.gd), read when they change and not each frame, and the plane feature or
## flat face that is picked to draw on. table_sketch.gd owns one while a sketch is open.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const Aim := preload("res://scripts/design_table/sketch3d/aim.gd")
const Targets := preload("res://scripts/design_table/sketch3d/targets.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const SketchPlane := preload("res://scripts/design_table/sketch3d/sketch_plane.gd")
const Session := preload("res://scripts/design_table/sketch3d/session.gd")
const PartShapes := preload("res://scripts/design_table/sketch3d/part_shapes.gd")
const BuildTree := preload("res://scripts/design_table/build_tree.gd")
const Visibility := preload("res://scripts/design_table/visibility.gd")
const AT_ONCE := 4000 ## triangles that are read in one go: more take longer than a frame may, and are read on another thread
const PICK := "Pull on a flat face or a plane to draw on"
const NOTHING := "Nothing there. Pull on a flat face or a plane" ## (the app's words, with a trigger for a tap)
const NOT_FLAT := "That face is not flat"
const TOO_OLD := "This backend can't give the part as it was at this sketch, so its corners, edges and faces aren't caught here."

var editor: Node
var table: Node3D
var session: Session
var picking := false ## the next pull picks a plane or a flat face. Set it with `set_picking`
var under := {} ## while picking: what the hand is on, as `plane_under` gives it

var _read: Variant = null ## what the shapes were read from, to know when that is another
var _token := 0


func _init(of_editor: Node, of_table: Node3D, of_session: Session) -> void:
	editor = of_editor
	table = of_table
	session = of_session
	session.shapes = PartShapes.new()
	editor.geometry_changed.connect(refresh)
	editor.view_changed.connect(refresh)
	refresh()


func close() -> void:
	set_picking(false)
	_token += 1
	editor.geometry_changed.disconnect(refresh)
	editor.view_changed.disconnect(refresh)


# What it can follow.

func _later() -> Array:
	## The features after this sketch that change the bodies. The server looks for what a sketch follows among the bodies before it, and numbers them there.
	var at: int = table.build.index_of(session.feature_id)
	return [] if at < 0 else _bodies_among(BuildTree.rolled_back_ids(table.build.features, at))


func _bodies_among(ids: Array) -> Array:
	return ids.filter(func(id: String) -> bool: return Visibility.category_of(table.build.row(id)) in Visibility.MESH_CATEGORIES)


func refresh() -> void:
	## Reads the bodies again when they are others than last time. Hidden ones are not among them.
	if table.table_copy == null:
		return
	var later := _later()
	var as_shown: bool = later == _bodies_among(table.build.rollback_excluded())
	var hidden: Array = table.build.mesh_hidden_ids()
	var from := [table.table_copy.mesh, table._view_empty, as_shown, later, hidden, table.is_blank()]
	if from == _read:
		return
	_read = from
	_token += 1
	if table.is_blank():
		session.shapes = PartShapes.new()
	elif as_shown:
		var copy: MeshInstance3D = table.table_copy
		var metas := {}
		for key in copy.get_meta_list():
			metas[key] = copy.get_meta(key)
		_take(null if table._view_empty else copy.mesh, metas)
	else:
		_fetch(later, hidden)


func _fetch(without: Array, hidden: Array) -> void:
	## The part as it was at this sketch: what is on the table has more in it, or less.
	var mine := _token
	var _stay := self # (the sketch may be left while this waits)
	session.shapes = PartShapes.new()
	if editor.api.has_method("supports_view_filters") and not await editor.api.supports_view_filters():
		if mine == _token:
			table.set_status(TOO_OLD)
		return
	var path := "/document/parts/%s/assembly-mesh.glb?quality=0.5" % editor.part_id
	for id in hidden:
		path += "&hidden_feature_ids=%s" % str(id).uri_encode()
	for id in without:
		path += "&rollback_excluded_feature_ids=%s" % str(id).uri_encode()
	var fetched: Dictionary = await editor.api.fetch_bytes(path)
	if mine != _token or not is_instance_valid(table):
		return
	var parsed: Dictionary = table._main.mesh_from_glb(fetched["bytes"]) if fetched["ok"] else {"ok": false}
	if not parsed["ok"]:
		_read = null # (asked again when something changes)
		table.set_status("Couldn't read the part as this sketch sees it, so its corners, edges and faces aren't caught now.")
		return
	_take(parsed["mesh"], parsed["metas"])


func _take(mesh: Mesh, metas: Dictionary) -> void:
	var triangles := PackedVector3Array() if mesh == null else mesh.get_faces()
	var read := func() -> PartShapes: return PartShapes.read(triangles, metas.get("face_ids", []), metas.get("body_ids", []), metas.get("topology", {}))
	if triangles.size() <= 3 * AT_ONCE:
		session.shapes = read.call()
		return
	var mine := _token
	var _stay := self
	var tree := table.get_tree()
	session.shapes = PartShapes.new()
	var done := []
	var task := WorkerThreadPool.add_task(func() -> void: done.append(read.call()))
	while not WorkerThreadPool.is_task_completed(task):
		await tree.process_frame
	WorkerThreadPool.wait_for_task_completion(task)
	if mine == _token:
		session.shapes = done[0]


# A plane to draw on.

func set_picking(on: bool) -> void:
	if on == picking:
		return
	picking = on
	under = {}
	session.adjust(func(d: Session.Drawing) -> void: d.note = "")
	var markers: Node3D = editor.markers
	if markers == null or not is_instance_valid(markers):
		return
	var at: int = table.build.index_of(session.feature_id)
	markers.set_not_offered(BuildTree.rolled_back_ids(table.build.features, at).map(func(id: String) -> String: return "plane:" + id) if on and at >= 0 else [])
	markers.set_markers_visible(on)
	markers.set_hover("")
	if on and session.aim != null:
		look(session.aim) # (the hand may be still)


func look(aim: Aim) -> bool:
	## While picking, each time the hand moves. True when it came to something else.
	var before: Variant = [under.get("plane", ""), under.get("face")]
	under = plane_under(aim)
	if editor.markers != null and is_instance_valid(editor.markers):
		editor.markers.set_hover(under.get("plane", ""))
	return before != [under.get("plane", ""), under.get("face")]


func look_away() -> void:
	## While picking, when the hand points at nothing here.
	under = {}
	if editor.markers != null and is_instance_valid(editor.markers):
		editor.markers.set_hover("")


func plane_under(aim: Aim) -> Dictionary:
	## The plane's square or the face the hand is on, the one in front: {at, plane (its key in plane_markers.gd) or face (as in PartShapes; null for a round one)}.
	## {} for nothing.
	var body := session.shapes.hit(aim)
	if aim.is_tip:
		var caught := Targets.new(State.new(), session.shapes.near(aim), aim).face()
		body = {} if caught == null else {"at": caught.at, "face": caught.face}
	var markers: Node3D = editor.markers
	if markers == null or not is_instance_valid(markers):
		return body
	var on: Dictionary = markers.nearest(G.vec(aim.origin), aim.at0 * Aim.FACE) if aim.is_tip else markers.intersect(G.vec(aim.origin), G.vec(aim.direction))
	if on.is_empty():
		return body
	var at := G.from(on["point"])
	if not body.is_empty():
		# On top of a face the plane was put there for this.
		var ahead := G.dist(body["at"], aim.origin) - G.dist(at, aim.origin)
		if ahead < -0.05:
			return body
	return {"at": at, "plane": on["plane"]}


func pick(aim: Aim) -> bool:
	## The trigger while picking. False when there is nothing to draw on, and then it goes on.
	var found := plane_under(aim)
	var plane := _plane_of(found)
	if plane == null:
		session.adjust(func(d: Session.Drawing) -> void: d.note = NOTHING if found.is_empty() else NOT_FLAT)
		return false
	set_picking(false)
	session.set_plane(plane)
	return true


func _plane_of(found: Dictionary) -> SketchPlane:
	var key: String = found.get("plane", "")
	if key.begins_with("plane:"):
		var row: Dictionary = table.build.row(key.trim_prefix("plane:"))
		return SketchPlane.picked(row["origin"], row["normal"], {"plane_feature_id": str(row["id"])})
	if key != "":
		return SketchPlane.named(key)
	var face: Variant = found.get("face")
	# Numbers on a face go from its nearest corner.
	return null if face == null else SketchPlane.picked(PartShapes.corner_near(face, found["at"]), face["normal"], {"face_ref": face["ref"]})
