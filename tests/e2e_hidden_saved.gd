extends SceneTree
## Talks to a real backend, LOCAL ONLY (same caveat as e2e_new_part.gd): a file saved with a body hidden, as the flat app saves it (Hide / Show is the part's state on the
## backend), opened here. The body is there but not shown, it is drawn see-through when its row is selected, Show brings it back, and the file saved after that has it shown.
## Run: DIDSA_NO_LANDING=1 DIDSA_SETTINGS_PATH=user://settings_test.cfg "$GODOT" --headless --path . --script res://tests/e2e_hidden_saved.gd
## Needs secrets.cfg to point at a running backend (tools/start_backend.sh).

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const FILE := "user://e2e_hidden_saved.didsa"


func wait_for(pred: Callable, frames := 900) -> bool:
	for i in frames:
		if pred.call():
			return true
		await process_frame
	return false


func saved_file(api) -> String:
	var got: Dictionary = await api.fetch_bytes("/document/export/native")
	return (got["bytes"] as PackedByteArray).get_string_from_utf8()


func _initialize() -> void:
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
	var url := str(cfg.get_value("backend", "url"))
	var key := str(cfg.get_value("backend", "api_key"))
	main.backend_url = url
	main.api_key = key
	var table = main.design_table
	table.configure_backend(url, key)
	var api = table.api
	table.surface.settle_seconds = 0.0
	var ed = table.editor

	# a part with one box, made here, hidden and saved as the flat app does it
	await main.new_assembly()
	await table.new_part()
	await wait_for(func() -> bool: return ed.state == "pick_plane")
	await ed.begin_sketch({"fixed": "XY"})
	table.manager.activate("rectangle")
	await ed.session.tap({"uv": Vector2(0, 0), "id": ""})
	await ed.session.tap({"uv": Vector2(60, 40), "id": ""})
	table.manager.activate("extrude")
	ed.options["boss"] = true
	ed.options["depth"] = 12.0
	await ed.apply_feature()
	await wait_for(func() -> bool: return not table.is_blank() and ed.state == "pick_plane")
	var part_id: String = ed.part_id
	await table.build.reload()
	var maker := ""
	for f in table.build.features:
		if str(f["type"]) == "extrude":
			maker = str(f["id"])
	table.close()
	await api.request(HTTPClient.METHOD_PATCH, "/document/parts/%s/visibility" % part_id, {"feature_ids": [maker], "hidden": true})
	var out := FileAccess.open(FILE, FileAccess.WRITE)
	out.store_string(await saved_file(api))
	out.close()

	main.mark_clean()
	await main.open_native_file(ProjectSettings.globalize_path(FILE))
	await wait_for(func() -> bool: return not main._load_busy)
	var part: MeshInstance3D = null
	for n in get_nodes_in_group("grabbable_parts"):
		if not n.is_queued_for_deletion() and HiddenBodies.shows_nothing(n):
			part = n
	print("SMOKE the file opened: the part whose body is saved hidden is there, not shown: ", part != null)
	if part == null:
		quit()
		return
	table.open()
	table.seat(part)
	await wait_for(func() -> bool: return ed.state == "pick_plane" and table.build.loaded_part == part_id and table.build.is_hidden(maker))
	print("SMOKE on the table its Build tab has it hidden: ", table.build.is_hidden(maker))
	table.build.select(maker)
	await wait_for(func() -> bool: return table.ghost.nodes().size() == 2, 200)
	print("SMOKE its row selected: drawn see-through, faces and edges: ", table.ghost.nodes().size() == 2)
	await table.build.toggle_hidden(maker)
	print("SMOKE Show: it is back on the table and in the part: ", table.ghost.nodes().is_empty() and not HiddenBodies.shows_nothing(part) and table.table_copy.mesh == part.mesh and part.mesh.get_aabb().size.is_equal_approx(Vector3(60, 40, 12)), " ", part.mesh.get_aabb().size)
	table.return_to_arena()
	print("SMOKE ...given back, it is shown: ", part.visible)
	print("SMOKE ...and a file saved now has nothing hidden of it: ", not (await saved_file(api)).contains("\"hidden_feature_ids\""))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))
	quit()
