extends SceneTree
## A guest for tests/e2e_session_frame.gd: this app a second time, which joins the session as anyone does, tries with its view token to change a frame, and writes down a few times
## a second what it sees, until the file `<out>.stop` is there (or two minutes are over).
##   godot --headless --path . --script res://tests/e2e/frame_guest.gd -- <hub> <code> <out.json>

var main


func sees() -> Dictionary:
	## Each part that is shown: its path -> how many corners its mesh has and how large it is, in its mm.
	var out := {}
	for p in main.session_world_parts():
		var n := p as MeshInstance3D
		var corners := 0
		if n.mesh != null:
			for i in n.mesh.get_surface_count():
				corners += n.mesh.surface_get_array_len(i)
		var size := n.mesh.get_aabb().size if n.mesh != null else Vector3.ZERO
		out[str(n.get_meta("instance_path", "?"))] = {"corners": corners, "size": [size.x, size.y, size.z], "drawn": n.is_visible_in_tree()}
	return out


func refused(part_id: String) -> int:
	## What the server answers when the guest's token is used to make a frame.
	var http := HTTPRequest.new()
	root.add_child(http)
	var headers := PackedStringArray(["Content-Type: application/json", "X-View-Token: %s" % main.session.client.view_token])
	http.request("%s/document/parts/%s/fabrication-features" % [main.session.client.backend_url, part_id], headers, HTTPClient.METHOD_POST, JSON.stringify({"state": {"sources": [], "sections": []}}))
	var answer: Array = await http.request_completed
	http.queue_free()
	return int(answer[1])


func _init() -> void:
	var given := OS.get_cmdline_user_args()
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://__nonexistent__.cfg"
	root.add_child(main)
	await process_frame
	main.session.allow_loopback = true
	var joined: Dictionary = await main.session.join_session(given[0], given[1])
	var out := {"joined": joined["ok"], "error": joined["error"]}
	var end := Time.get_ticks_msec() + 120000
	while Time.get_ticks_msec() < end and not FileAccess.file_exists(given[2] + ".stop"):
		if main.is_observer():
			out["parts"] = sees()
			out["backend"] = main.has_backend()
			out["hands_only_look"] = main.session_hands().all(func(h: Node) -> bool: return h.view_only)
			if not out.has("refused") and main.session.client.view_token != "":
				out["refused"] = 0
				out["refused"] = await refused(str(main.session.observer.model_source.get("root_part_id", "")))
		var file := FileAccess.open(given[2] + ".part", FileAccess.WRITE)
		file.store_string(JSON.stringify(out))
		file.close()
		DirAccess.rename_absolute(given[2] + ".part", given[2])
		await create_timer(0.2).timeout
	quit()
