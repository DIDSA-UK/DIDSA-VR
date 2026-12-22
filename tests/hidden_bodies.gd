extends SceneTree
## What a file has SAVED hidden (scripts/hidden_bodies.gd): bodies come with their part and are taken out of what is drawn, a part with every body hidden and a hidden
## component come not visible; all of it can be found (drawn see-through while selected) and shown again. Hide / Show on the design table's BUILD tab is the part's: the
## backend is told, every copy in the arena follows, and it is taken back if the backend refuses. Fake backend; the glb is a real one (fixtures/make_hidden_bodies_glb.py).
## Run: "$GODOT" --headless --path . --script res://tests/hidden_bodies.gd  (see tests/README.md); the round trip through a real file is tests/e2e_hidden_saved.gd

const Rig := preload("res://tests/helpers/table_rig.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const MateHealth := preload("res://scripts/design_table/mate_health.gd")
const ProjectSave := preload("res://scripts/project_save.gd")
const NativeCompose := preload("res://scripts/native_compose.gd")
const Room := preload("res://scripts/room/room.gd")


class RefuseShow extends RefCounted:
	## The fake, but a Show (or, with `path`, a read of exactly that) fails.
	var _inner
	var _path := ""
	func _init(inner, path := "") -> void:
		_inner = inner
		_path = path
	func is_configured() -> bool:
		return true
	func request(method: int, path: String, body = null, timeout := 0.0) -> Dictionary:
		if (_path == "" and path.ends_with("/visibility") and not body["hidden"]) or (_path != "" and path == _path):
			return {"ok": false, "code": 0, "json": null, "error": "no answer"}
		return await _inner.request(method, path, body)
	func fetch_bytes(path: String) -> Dictionary:
		return await _inner.fetch_bytes(path)


class SlowRead extends RefCounted:
	## The fake, but the answer to a read of the part's saved list (as it was when asked) waits for `go`.
	var _inner
	var reading := false
	var go := false
	func _init(inner) -> void:
		_inner = inner
	func is_configured() -> bool:
		return true
	func request(method: int, path: String, body = null) -> Dictionary:
		var answer: Dictionary = await _inner.request(method, path, body)
		if method == HTTPClient.METHOD_GET and path.count("/") == 3 and path.begins_with("/document/parts/"):
			reading = true
			while not go:
				await Engine.get_main_loop().process_frame
		return answer
	func fetch_bytes(path: String) -> Dictionary:
		return await _inner.fetch_bytes(path)


func triangles(mesh: Mesh) -> int:
	return mesh.get_faces().size() / 3


func near(a: Vector3, b: Vector3) -> bool:
	return a.distance_to(b) < 0.01 # (an imported mesh's vertices are packed)


func surface(x: float, indexed: bool, material: Material) -> Array:
	## Two triangles at x and two at x + 10.
	var v := PackedVector3Array()
	for at in [x, x + 10.0]:
		v.append_array([Vector3(at, 0, 0), Vector3(at + 1, 0, 0), Vector3(at, 1, 0), Vector3(at + 1, 0, 0), Vector3(at + 1, 1, 0), Vector3(at, 1, 0)])
	var arrays := []
	arrays.resize(Mesh.ARRAY_MAX)
	arrays[Mesh.ARRAY_VERTEX] = v
	if indexed:
		arrays[Mesh.ARRAY_INDEX] = PackedInt32Array(range(v.size()))
	return [arrays, material]


func _initialize() -> void:
	# --- the split itself, on a mesh of two looks, one of them indexed
	var red := StandardMaterial3D.new()
	var blue := StandardMaterial3D.new()
	var mesh := ArrayMesh.new()
	for s in [surface(0.0, false, red), surface(100.0, true, blue)]:
		mesh.add_surface_from_arrays(Mesh.PRIMITIVE_TRIANGLES, s[0])
		mesh.surface_set_material(mesh.get_surface_count() - 1, s[1])
	var whole := {"mesh": mesh, "face_ids": [0, 1, 0, 1, 2, 3, 2, 3], "body_ids": ["a", "a", "b#1", "b#1", "a", "a", "c", "c"], "topology": {"a": {}, "b#1": {}, "c": {}}}
	var got := HiddenBodies.split(whole, ["b#1", "c"])
	print("SMOKE two bodies out: the other's triangles stay, in order, each look its own material: ", got["mesh"].get_surface_count() == 2 and got["mesh"].surface_get_material(0) == red and got["mesh"].surface_get_material(1) == blue
		and got["metas"]["body_ids"] == ["a", "a", "a", "a"] and got["metas"]["face_ids"] == [0, 1, 2, 3] and triangles(got["mesh"]) == 4 and got["metas"]["topology"].keys() == ["a"])
	print("SMOKE ...its bounds are what is left, and the whole is kept: ", near(got["mesh"].get_aabb().end, Vector3(101, 1, 0)) and got["metas"][HiddenBodies.WHOLE] == whole)
	got = HiddenBodies.split(whole, ["a", "b#1"])
	print("SMOKE a look with nothing left is gone: ", got["mesh"].get_surface_count() == 1 and got["mesh"].surface_get_material(0) == blue)
	got = HiddenBodies.split(whole, ["a", "b#1", "c"])
	print("SMOKE everything hidden: an empty mesh, the whole kept: ", got["mesh"].get_surface_count() == 0 and got["metas"]["body_ids"] == [] and got["metas"][HiddenBodies.WHOLE] == whole)
	got = HiddenBodies.split(whole, [])
	print("SMOKE nothing hidden: the whole mesh, not marked: ", got["mesh"] == mesh and not got["metas"].has(HiddenBodies.WHOLE))
	print("SMOKE a feature's bodies, split ones too: ", HiddenBodies.bodies_of(whole, ["b", "c"]) == ["b#1", "c"])

	print("SMOKE a placed part's file is not saved with the hidden list it was READ with (the backend writes the one of now): ", ProjectSave._kept_extras({"hidden_feature_ids": ["b"], "views": 1}, '{"hidden_feature_ids": ["c"]}') == {"views": 1}
		and ProjectSave._kept_extras({"hidden_feature_ids": ["b"]}, "{}") == {"hidden_feature_ids": ["b"]})

	var old_file := {"features": [{"id": "x"}, {"id": "y"}]}
	NativeCompose._take_over_hidden(old_file, ["x", "gone"])
	var newer := {"features": [{"id": "x"}, {"id": "y"}], "hidden_feature_ids": ["y"]}
	NativeCompose._take_over_hidden(newer, ["x"])
	print("SMOKE ...an older placed file's list is handed to the backend as the part's own; a newer file's own list wins: ", old_file["hidden_feature_ids"] == ["x"] and newer["hidden_feature_ids"] == ["y"])

	var solo := MeshInstance3D.new()
	solo.mesh = HiddenBodies.split(whole, ["a", "b#1", "c"])["mesh"]
	HiddenBodies.put_metas(solo, HiddenBodies.split(whole, ["a", "b#1", "c"])["metas"])
	print("SMOKE a part that shows nothing is still somewhere (Frame, the leader line): ", HiddenBodies.place_of(solo) == mesh.get_aabb())
	solo.free()

	# --- a file with things saved hidden
	var rig = Rig.new()
	await rig.boot(self, false)
	var main = rig.main
	var table = rig.table
	var fake = rig.fake
	var bytes := FileAccess.get_file_as_bytes("res://tests/fixtures/hidden_bodies.glb")
	main._show_model(bytes, "", 0.001)
	await rig.frames(3)
	var plate: MeshInstance3D
	var peg: MeshInstance3D
	var clip: MeshInstance3D
	for n in get_nodes_in_group("grabbable_parts"):
		if not n.is_queued_for_deletion():
			match str(n.get_meta("occurrence_id", "")):
				"": plate = n
				"occ_peg": peg = n
				"occ_clip": clip = n
	var bodies: Array = HiddenBodies.whole_of(plate)["body_ids"]
	var body_a := str(bodies[0])
	var body_b := str(bodies[bodies.size() - 1])
	print("SMOKE a part with one body hidden is drawn, picked and measured without it: ", plate.visible and near(plate.mesh.get_aabb().size, Vector3(10, 10, 10)) and not (plate.get_meta("body_ids") as Array).has(body_b)
		and not (plate.get_meta("topology") as Dictionary).has(body_b) and (plate.get_meta("body_ids") as Array).size() == triangles(plate.mesh))
	print("SMOKE a part with its only body hidden and a hidden component are there, not drawn: ", peg != null and HiddenBodies.shows_nothing(peg) and clip != null and not clip.visible)
	print("SMOKE ...the grip does not find them, and Fit and a room do not count them: ", main._two_hand._model_bounds().size.is_equal_approx(plate.global_transform.basis.get_scale() * plate.get_aabb().size)
		and near(Room.content_bounds(plate.get_parent()).size, plate.get_aabb().size))
	rig.r.global_position = peg.global_transform * HiddenBodies.box_of(peg).get_center()
	print("SMOKE ...even in the middle of one: ", rig.r._find_grab_target() != peg)
	main.select_tree_members(["occ_peg"], [peg], "Peg")
	await rig.frames(2)
	print("SMOKE ...one selected from the tree is drawn see-through: ", main.hidden_selection.ghost_of(peg) != null)
	main.set_tree_members_visible([clip], true, "Clip")
	print("SMOKE ...and Show brings a hidden component back: ", clip.visible)
	main.set_tree_members_visible([clip], false, "Clip")
	main.clear_tree_selection()

	var hidden_face := MateHealth.signature(plate, body_b, 0)
	print("SMOKE a mate's face on the hidden body is still that face: ", not hidden_face.is_empty())

	# --- the plate on the table
	var plate_id := str(plate.get_meta("owner_part_id"))
	fake.mesh_bytes = bytes
	fake.filtered_mesh_bytes = bytes
	fake.saved_hidden = {plate_id: [body_b]}
	fake.feature_rows = {plate_id: [
		{"type": "sketch", "id": "sk_a", "sketch_id": "sA", "plane_feature_id": null},
		{"type": "extrude", "id": body_a, "sketch_feature_id": "sk_a", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 10.0},
		{"type": "sketch", "id": "sk_b", "sketch_id": "sB", "plane_feature_id": null},
		{"type": "extrude", "id": body_b, "sketch_feature_id": "sk_b", "extrude_type": "boss", "start_distance": 0.0, "end_distance": 10.0},
	]}
	main.visibility_ruled_parts.clear()
	main.mark_clean()
	main._native_extras["hidden_feature_ids"] = ["other_part_feature"]
	table.seat(plate)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await table.build.reload()
	print("SMOKE the Build tab knows what the part has saved hidden: ", table.build.is_hidden(body_b) and not table.build.is_hidden(body_a) and not main.document_dirty)
	table.tree.show_tab("build")
	table.build.select(body_b)
	await rig.frames(3)
	var faces: Array = table.ghost.nodes().filter(func(n): return n.material_override == table.ghost._face_material)
	print("SMOKE ...and a saved hidden body selected there is drawn see-through, in its place: ", faces.size() == 1 and absf(faces[0].get_aabb().position.x - 30.0) < 0.01)
	fake.calls.clear()
	await table.build.toggle_hidden(body_b)
	var told: Array = fake.calls.filter(func(c): return str(c[0]).ends_with("/visibility"))
	print("SMOKE Show: the backend is told, once: ", told.size() == 1 and told[0][1] == {"feature_ids": [body_b], "hidden": false} and fake.saved_hidden[plate_id] == [])
	print("SMOKE ...the arena's part and the table's copy have the body: ", near(plate.mesh.get_aabb().size, Vector3(40, 10, 10)) and not plate.has_meta(HiddenBodies.WHOLE) and table.table_copy.mesh == plate.mesh)
	print("SMOKE ...another part's hidden features are left alone, and the change is one to save: ", main.hidden_feature_ids().has("other_part_feature") and main.document_dirty)
	fake.fail = "/visibility"
	await table.build.set_hidden(["sk_a", "sk_b", body_b])
	await table.build.toggle_hidden(body_a)
	print("SMOKE the backend refuses: nothing is hidden, and it says so: ", not table.build.is_hidden(body_a) and near(plate.mesh.get_aabb().size, Vector3(40, 10, 10)) and table.status().begins_with("Couldn't hide it"))
	fake.fail = ""
	await table.build.toggle_hidden(body_a)
	print("SMOKE hidden: the arena's part goes without it: ", absf(plate.mesh.get_aabb().position.x - 30.0) < 0.01 and not (plate.get_meta("body_ids") as Array).has(body_a))
	await table.build.toggle_hidden(body_b)
	print("SMOKE every body hidden: ", HiddenBodies.shows_nothing(plate))
	table.return_to_arena()
	await rig.frames(2)
	print("SMOKE ...given back, nothing of the part is drawn: ", HiddenBodies.shows_nothing(plate) and plate.visible)
	table.seat(plate)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await table.build.reload()
	await table.build.toggle_hidden(body_a)
	table.return_to_arena()
	await rig.frames(2)
	print("SMOKE ...one shown again on the table: given back, the part is shown, with that body only: ", plate.visible and near(plate.mesh.get_aabb().size, Vector3(10, 10, 10)))
	# hide and show in one press, the show refused: the hide is kept, everywhere; the show is not
	main._native_extras["hidden_feature_ids"] = [body_b]
	main.hide_bodies_of([plate], [body_b])
	table.seat(plate)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await table.build.reload()
	rig.ed.api = RefuseShow.new(fake)
	await table.build.set_hidden([body_a])
	print("SMOKE hide A and show B, the show refused: both are hidden, in the list and in the world: ", table.build.is_hidden(body_a) and table.build.is_hidden(body_b) and HiddenBodies.shows_nothing(plate))
	rig.ed.api = fake
	# a paint made since the file was read is on the part after a Show
	main._appearance_tool._model = {"parts": {plate_id: {"occurrences": {}, "appearance_overrides": [{"path": "", "body_id": body_a, "appearance": {"colour": "#FF0000"}}]}}}
	main._appearance_tool.world_root = plate_id
	await table.build.set_hidden([])
	print("SMOKE shown again with the paint it has now: ", plate.mesh.get_surface_count() == 2 and near(plate.mesh.get_aabb().size, Vector3(40, 10, 10)))
	await table.build.set_hidden([body_b])
	print("SMOKE one look left is worn over the part...: ", plate.material_override != null)
	main._appearance_tool.forget() # (an edit does this)
	await table.build.set_hidden([])
	print("SMOKE ...and does not stay on when the other body is back: ", plate.material_override == null and table.table_copy.material_override == null)
	# Return pressed before the backend has answered
	table.build.toggle_hidden(body_b)
	table.return_to_arena()
	table.seat(clip)
	await rig.frames(10)
	print("SMOKE returned while a Hide is on its way: the part in the world follows, the one now on the table is not touched: ", near(plate.mesh.get_aabb().size, Vector3(10, 10, 10)) and near(clip.mesh.get_aabb().size, Vector3(4, 4, 4)))
	table.return_to_arena()
	# the saved list could not be read: asked again
	main.saved_hidden_read.clear()
	main._native_extras.erase("hidden_feature_ids")
	fake.saved_hidden = {plate_id: [body_b]}
	rig.ed.api = RefuseShow.new(fake, "/document/parts/" + plate_id)
	table.seat(plate)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await table.build.reload()
	var unknown: bool = not table.build.is_hidden(body_b)
	main.hide_bodies_of([plate], [body_a])
	print("SMOKE a body that is not drawn stays so when another is hidden, listed or not: ", HiddenBodies.shows_nothing(plate))
	main.hide_bodies_of([plate], [], [body_a])
	rig.ed.api = fake
	await table.build.reload()
	print("SMOKE the saved list could not be read: the next reload has it: ", unknown and table.build.is_hidden(body_b))
	# a press while the saved list is being read is not undone by the load rule or the answer
	main.saved_hidden_read.clear()
	main.visibility_ruled_parts.clear()
	rig.ed.api = SlowRead.new(fake)
	var reading := [false]
	(func() -> void:
		await table.build.reload()
		reading[0] = true).call()
	for i in 200:
		if rig.ed.api.reading:
			break
		await process_frame
	await table.build.set_hidden([])
	rig.ed.api.go = true
	for i in 200:
		if reading[0]:
			break
		await process_frame
	print("SMOKE Show all pressed while the saved list is being read stays: ", reading[0] and not main.hidden_feature_ids().any(func(id): return id in ["sk_a", "sk_b", body_a, body_b]))
	rig.ed.api = fake
	table.return_to_arena()
	table.seat(clip)
	table.return_to_arena()
	print("SMOKE a part that was not shown goes back not shown: ", not clip.visible)
	quit()
