extends SceneTree
## What a file has SAVED hidden (scripts/hidden_bodies.gd): bodies come with their part and are taken out of what is drawn, a part with every body hidden and a hidden
## component come not visible; all of it can be found (drawn see-through while selected) and shown again. Hide / Show on the design table's BUILD tab is the part's: the
## backend is told, every copy in the arena follows, and it is taken back if the backend refuses. Fake backend; the glb is a real one (fixtures/make_hidden_bodies_glb.py).
## Run: "$GODOT" --headless --path . --script res://tests/hidden_bodies.gd  (see tests/README.md); the round trip through a real file is tests/e2e_hidden_saved.gd

const Rig := preload("res://tests/helpers/table_rig.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")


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
	print("SMOKE everything hidden: the whole mesh, marked: ", got["mesh"] == mesh and got["metas"].has(HiddenBodies.ALL_HIDDEN))
	got = HiddenBodies.split(whole, [])
	print("SMOKE nothing hidden: the whole mesh, not marked: ", got["mesh"] == mesh and not got["metas"].has(HiddenBodies.ALL_HIDDEN) and not got["metas"].has(HiddenBodies.WHOLE))
	print("SMOKE a feature's bodies, split ones too: ", HiddenBodies.bodies_of(whole, ["b", "c"]) == ["b#1", "c"])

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
	print("SMOKE a part with its only body hidden and a hidden component are there, not shown: ", peg != null and not peg.visible and peg.mesh != null and clip != null and not clip.visible)
	main.select_tree_members(["occ_peg"], [peg], "Peg")
	await rig.frames(2)
	print("SMOKE ...one selected from the tree is drawn see-through: ", main.hidden_selection.ghost_of(peg) != null)
	main.set_tree_members_visible([clip], true, "Clip")
	print("SMOKE ...and Show brings a hidden component back: ", clip.visible)
	main.clear_tree_selection()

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
	await table.build.toggle_hidden(body_a)
	print("SMOKE the backend refuses: nothing is hidden, and it says so: ", not table.build.is_hidden(body_a) and near(plate.mesh.get_aabb().size, Vector3(40, 10, 10)) and table.status().begins_with("Couldn't hide it"))
	fake.fail = ""
	await table.build.toggle_hidden(body_a)
	print("SMOKE hidden: the arena's part goes without it: ", absf(plate.mesh.get_aabb().position.x - 30.0) < 0.01 and not (plate.get_meta("body_ids") as Array).has(body_a))
	await table.build.toggle_hidden(body_b)
	print("SMOKE every body hidden: ", plate.has_meta(HiddenBodies.ALL_HIDDEN))
	table.return_to_arena()
	await rig.frames(2)
	print("SMOKE ...given back, the part is not shown: ", not plate.visible)
	table.seat(plate)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane")
	await table.build.reload()
	await table.build.toggle_hidden(body_a)
	table.return_to_arena()
	await rig.frames(2)
	print("SMOKE ...one shown again on the table: given back, the part is shown, with that body only: ", plate.visible and near(plate.mesh.get_aabb().size, Vector3(10, 10, 10)))
	table.seat(peg)
	table.return_to_arena()
	print("SMOKE a part that was not shown goes back not shown: ", not peg.visible)
	quit()
