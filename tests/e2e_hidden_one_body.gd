extends SceneTree
## Talks to a real backend, LOCAL ONLY (same caveat as e2e_new_part.gd): a file with ONE of the two bodies of an extrude hidden, as the flat app saves it (`hidden_body_ids`,
## DIDSA-CAD bug report 2026-12-29), opened here. The world shows the other one, a file saved here keeps it, and the feature's row and Show all bring both back.
## Run: DIDSA_NO_LANDING=1 DIDSA_SETTINGS_PATH=user://settings_test.cfg "$GODOT" --headless --path . --script res://tests/e2e_hidden_one_body.gd
## Needs secrets.cfg to point at a running backend (tools/start_backend.sh).

const UiFeedback := preload("res://scripts/ui/ui_feedback.gd")
const HiddenBodies := preload("res://scripts/hidden_bodies.gd")
const FILE := "user://e2e_hidden_one_body.didsa"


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

	# a part with two boxes, made here, hidden and saved as the flat app does it
	await main.new_assembly()
	await table.new_part()
	await wait_for(func() -> bool: return ed.state == "pick_plane")
	await ed.begin_sketch({"fixed": "XY"})
	table.manager.activate("rectangle")
	await ed.session.tap({"uv": Vector2(0, 0), "id": ""})
	await ed.session.tap({"uv": Vector2(60, 40), "id": ""})
	await ed.session.tap({"uv": Vector2(100, 0), "id": ""})
	await ed.session.tap({"uv": Vector2(130, 40), "id": ""})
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
	var hide_one := func() -> bool: return (await api.request(HTTPClient.METHOD_PATCH, "/document/parts/%s/visibility" % part_id, {"body_ids": [maker + "#0"], "hidden": true}))["ok"]
	print("SMOKE one of the extrude's two bodies hidden, by the flat app: ", await hide_one.call())
	var out := FileAccess.open(FILE, FileAccess.WRITE)
	out.store_string(await saved_file(api))
	out.close()

	main.mark_clean()
	await main.open_native_file(ProjectSettings.globalize_path(FILE))
	await wait_for(func() -> bool: return not main._load_busy)
	var part: MeshInstance3D = null
	for n in get_nodes_in_group("grabbable_parts"):
		if not n.is_queued_for_deletion() and n is MeshInstance3D and not (HiddenBodies.whole_of(n)["body_ids"] as Array).is_empty():
			part = n
	if part == null:
		print("SMOKE the file opened: ", false)
		quit()
		return
	print("SMOKE the file opened: only that body is not drawn: ", HiddenBodies.missing_from(part) == [maker + "#0"])
	print("SMOKE a file saved now still has it hidden: ", (await saved_file(api)).contains("\"hidden_body_ids\""))
	table.open()
	table.seat(part)
	await wait_for(func() -> bool: return ed.state == "pick_plane" and table.build.loaded_part == part_id)
	print("SMOKE on the table: its feature is not hidden: ", not table.build.is_hidden(maker))
	await table.build.toggle_hidden(maker)
	print("SMOKE its row's Hide: both are hidden: ", HiddenBodies.shows_nothing(part))
	await table.build.toggle_hidden(maker)
	print("SMOKE ...and Show: both are shown: ", HiddenBodies.missing_from(part).is_empty() and table.table_copy.mesh == part.mesh)
	print("SMOKE ...and a file saved now has nothing hidden: ", not (await saved_file(api)).contains("hidden_body_ids"))

	# Show all: the row says "shown", so what is hidden inside it is only the backend's to know
	table.return_to_arena()
	await hide_one.call()
	main.mark_clean()
	await main.open_native_file(ProjectSettings.globalize_path(FILE))
	await wait_for(func() -> bool: return not main._load_busy)
	for n in get_nodes_in_group("grabbable_parts"):
		if not n.is_queued_for_deletion() and n is MeshInstance3D and not (HiddenBodies.whole_of(n)["body_ids"] as Array).is_empty():
			part = n
	table.open()
	table.seat(part)
	await wait_for(func() -> bool: return ed.state == "pick_plane" and table.build.loaded_part == part_id)
	print("SMOKE opened again: one is not drawn: ", HiddenBodies.missing_from(part) == [maker + "#0"])
	await table.build.set_all_visible(true)
	print("SMOKE Show all: both are shown: ", HiddenBodies.missing_from(part).is_empty() and table.table_copy.mesh == part.mesh)
	print("SMOKE ...and a file saved now has nothing hidden: ", not (await saved_file(api)).contains("hidden_body_ids"))
	DirAccess.remove_absolute(ProjectSettings.globalize_path(FILE))
	quit()
