extends "res://tests/design_table_sketch3d.gd"
## Talks to a real backend, LOCAL ONLY (as the other e2e_*.gd tests): a part with only a sketch in the world (brief G4). A frame is drawn on a new part, To arena, it is
## gripped by a line and moved, saved, opened again: there with its lines, at its place. On the table it is swept, and has a body.
## Run: DIDSA_NO_LANDING=1 DIDSA_SETTINGS_PATH=user://settings_test.cfg "$GODOT" --headless --path . --script res://tests/e2e_world_sketches.gd   (needs secrets.cfg and tools/start_backend.sh)

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const FILE := "user://e2e_world_sketches.didsa"


func tell(what: String, ok: bool, note: Variant = "") -> void:
	say(what, ok)
	if not ok:
		print("  | ", note)


func the_part() -> MeshInstance3D:
	var found := get_nodes_in_group("grabbable_parts").filter(func(n: Node) -> bool: return not n.is_queued_for_deletion())
	return found[0] if found.size() == 1 else null


func _init() -> void:
	var cfg := ConfigFile.new()
	if cfg.load("res://secrets.cfg") != OK:
		print("SMOKE SKIPPED: no secrets.cfg, this test needs a running local backend, see tests/README.md")
		quit()
		return
	var main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	UiFeedback.reduce_motion = true
	var origin: XROrigin3D = main.get_node("XROrigin3D")
	origin.get_node("XRCamera3D").position = Vector3(0, 1.6, 0)
	main.assembly_root.transform = Transform3D(Basis.IDENTITY.scaled(Vector3.ONE * 0.001), Vector3(0, 1.0, -1.0))
	main.backend_url = str(cfg.get_value("backend", "url"))
	main.api_key = str(cfg.get_value("backend", "api_key"))
	rig = Rig.new()
	rig.tree = self
	rig.main = main
	rig.table = main.design_table
	rig.ed = rig.table.editor
	rig.r = origin.get_node("RightController")
	origin.get_node("LeftController").position = Vector3(-0.5, 1.0, -0.2)
	var table = rig.table
	table.configure_backend(main.backend_url, main.api_key)
	main._mates_tool.configure_backend(main.backend_url, main.api_key) # (it saves the pose of what is moved)
	table.surface.settle_seconds = 0.0
	ts = rig.ed.sketch3d
	await main.new_assembly()
	table.open()
	await table.new_part()
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane", 900)
	await rig.ed.load_server_features()
	tell("the server gives the lines of sketches", rig.ed.server_has("glb.sketches"))
	if not rig.ed.server_has("glb.sketches"):
		quit() # (nothing below can work)
		return

	# --- a frame: a leg of 400, a beam of 600, a leg down
	await ts.start()
	await rig.settle(func() -> bool: return ts.is_open(), 900)
	table.apply_pose(table.pivot.position, table.pivot.basis.orthonormalized(), table.user_scale * 0.15) # (made small first: what is past the table's edge can not be pointed at)
	table.manip.pose_changed()
	await rig.frames(8)
	for step in [[[0, 200, 0], "400"], [[300, 400, 0], "600"], [[600, 200, 0], "400"]]:
		await tip_to(step[0])
		await type(step[1])
		await pull()
	await b()
	tell("three lines are drawn", state().lines.size() == 3, state().lines.size())
	var part_id: String = rig.ed.part_id

	# --- To arena, with the sketch still open: what was drawn is saved on the way
	var node: MeshInstance3D = table.seated
	table.return_to_arena()
	tell("To arena, and no question", table.seated == null and is_instance_valid(node) and node.visible, table.status())
	await rig.settle(func() -> bool: return is_instance_valid(node) and node.has_node("SketchLines"), 900)
	var box := HiddenBodies.place_of(node)
	tell("its lines are there, all of them", node.has_node("SketchLines") and box.size.is_equal_approx(Vector3(600, 400, 0)) and WorldSketches.of_part(node).lines_of().size() == 3, box)
	table.close()

	# --- gripped by its beam and moved
	var hand = rig.r
	hand.steadiness = 0
	hand.laser_select_enabled = true
	hand.global_transform = Transform3D(Basis.IDENTITY, node.global_transform * Vector3(300, 200, 0))
	tell("the middle of the frame is empty", hand._find_grab_target() == null)
	hand.global_position = node.global_transform * Vector3(300, 400, 0) + Vector3(0, 0.01, 0)
	await rig.frames(2)
	hand._try_grab()
	var held: bool = hand.held_node == node
	var before := node.global_position
	hand.global_position += Vector3(0.2, 0.1, -0.3)
	await rig.frames(3)
	hand._try_release()
	tell("gripped by its beam and moved", held and node.global_position.distance_to(before + Vector3(0.2, 0.1, -0.3)) < 0.001, node.global_position - before)
	var pose := node.transform
	await rig.settle(func() -> bool: return main._mates_tool._persist.values().all(func(e: Dictionary) -> bool: return not e["running"] and e["pose"] == null), 300)

	# --- saved, and opened again
	var got: Dictionary = await table.api.fetch_bytes("/document/export/native")
	var out := FileAccess.open(FILE, FileAccess.WRITE)
	out.store_buffer(got["bytes"])
	out.close()
	main.mark_clean()
	await main.open_native_file(ProjectSettings.globalize_path(FILE))
	await rig.settle(func() -> bool: return not main._load_busy and the_part() != node and the_part() != null, 900)
	node = the_part()
	tell("the file opened again: it is there with its lines", node != null and node.has_node("SketchLines") and HiddenBodies.place_of(node).size.is_equal_approx(Vector3(600, 400, 0)))
	tell("...where it was put", node != null and node.transform.origin.distance_to(pose.origin) < 0.5, node.transform.origin - pose.origin if node != null else null)
	if node == null:
		quit()
		return

	# --- on the table, swept
	table.open()
	table.seat(node)
	await rig.settle(func() -> bool: return rig.ed.state == "pick_plane" and table.build.loaded_part != "", 900)
	part_id = rig.ed.part_id
	tell("on the table it is held at the size of its lines", table.is_blank() and table.part_box().size.is_equal_approx(Vector3(600, 400, 0)))
	await rig.ed.begin_sketch({"fixed": "XZ"})
	table.manager.activate("rectangle")
	await rig.ed.session.tap({"uv": Vector2(-20, -20), "id": ""})
	await rig.ed.session.tap({"uv": Vector2(20, 20), "id": ""})
	table.manager.deactivate()
	var profile: String = rig.ed.session.feature_id
	await rig.ed.finish_sketch()
	await table.build.reload()
	var path_row: Dictionary = table.build.features.filter(func(f: Dictionary) -> bool: return f["type"] == "sketch_3d")[0]
	var refs: Array = path_row["state"]["lines"].map(func(l: Dictionary) -> Dictionary: return {"sketch_3d_feature_id": path_row["id"], "sketch_3d_line_id": l["id"]})
	# (by the server's own route: choosing a 3D path at the table is brief G3's)
	var swept: Dictionary = await table.api.request(HTTPClient.METHOD_POST, "/document/parts/%s/sweep-features" % part_id, {"sketch_feature_id": profile, "path_refs": refs, "mode": "boss", "target_body_ids": []})
	await rig.ed.refresh_geometry()
	tell("swept: the part has a body, and the lines have made way for it", swept["ok"] and not table.is_blank() and node.mesh.get_surface_count() > 0, swept["error"])
	table.return_to_arena()
	await rig.frames(5)
	tell("...in the world too", node.visible and not node.has_node("SketchLines") and node.mesh.get_aabb().size.x > 600.0, node.mesh.get_aabb().size)
	main.view_modes.set_sketch_choice(WorldSketches.Choice.ALL)
	tell("...and with All they stay away: the sweep has used both sketches", not node.has_node("SketchLines"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))
	quit()
