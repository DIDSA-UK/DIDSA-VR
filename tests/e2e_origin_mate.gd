extends SceneTree
## Talks to a real backend, LOCAL ONLY (same caveat as e2e_mates.gd): O5b's Mate to origin (DIDSA-CAD docs/origin-scope.md section 8, owner decision D1) and an Origin-to-Origin mate.
## assembly.didsa loads through the real import; a placed component that is not grounded is floated if need be and moved off the origin, then
##   * Mate to origin (mates_tool.mate_to_origin: the component's pose written, then POST .../occurrences/{id}/mate-to-origin) answers with three mates, the backend's
##     constraint-status reads the component fully constrained with 0 DOF, and its node sits at the assembly's origin, turned to its axes;
##   * a second Mate to origin is refused in words (`already_mated_to_origin`);
##   * a grounded component is refused before anything is sent (D1);
##   * an Origin-to-Origin mate made from picks (the component's XY plane to the assembly's XY plane, `plane_ref {fixed_plane}` on the occurrence and on the root `occurrence_id ""`) is
##     created, listed with its fixed_plane references, and lit (the mate's `plane_ref` is skipped as an Origin plane, which is said).
## Run: DIDSA_NO_LANDING=1 DIDSA_SETTINGS_PATH=user://settings_test.cfg "$GODOT" --headless --path . --script res://tests/e2e_origin_mate.gd
## Needs secrets.cfg to point at a running backend with `origin.mates` and assembly.didsa in the project root.

var main


func check(what: String, ok: bool, detail := "") -> void:
	print("SMOKE ", what, ": ", ok, detail)


func frames(n: int = 3) -> void:
	for i in n:
		await process_frame


func _initialize() -> void:
	if not FileAccess.file_exists("res://secrets.cfg") or not FileAccess.file_exists("res://assembly.didsa"):
		print("SMOKE SKIPPED: needs secrets.cfg (a running backend) and assembly.didsa in the project root")
		quit()
		return
	main = load("res://scenes/main.tscn").instantiate()
	main.secrets_file_path = "res://secrets.cfg"
	root.add_child(main)
	await process_frame
	var started := Time.get_ticks_msec()
	while Time.get_ticks_msec() - started < 60000 and not (main.status_text.begins_with("Loaded ") or main.status_text.contains("failed")):
		await process_frame
	if not main.status_text.begins_with("Loaded "):
		print("SMOKE FAILED: the model did not load: ", main.status_text)
		quit(1)
		return
	var tool = main._mates_tool
	var candidates: Array = []
	for node in get_nodes_in_group("grabbable_parts"):
		var ref: Dictionary = tool.MeshIdentity.occurrence_ref_for(node)
		if not ref.is_empty() and str(ref.get("occurrence_id", "")) != "" and not str(ref["occurrence_id"]).contains("/"):
			candidates.append(node)
	check("two placed top-level components to work with", candidates.size() >= 2)
	var owner_id: String = tool.MeshIdentity.occurrence_ref_for(candidates[0])["owner_part_id"]
	await tool.refresh_mates(owner_id)
	var free: Node3D = candidates[0]
	var grounded: Node3D = candidates[1]
	var free_ref: Dictionary = tool.MeshIdentity.occurrence_ref_for(free)
	var g_ref: Dictionary = tool.MeshIdentity.occurrence_ref_for(grounded)
	var occ_id := str(free_ref["occurrence_id"])
	var label := str(free.name)
	check("one component is floated and the other grounded (the backend took both)", await tool.set_occurrence_fixed(owner_id, occ_id, false, label, false) and await tool.set_occurrence_fixed(owner_id, str(g_ref["occurrence_id"]), true, str(grounded.name), false))

	# --- a grounded component is refused before anything is sent
	var before_requests: int = tool.stat_requests
	var refused: Dictionary = await tool.mate_to_origin(owner_id, str(g_ref["occurrence_id"]), str(grounded.name))
	check("D1: a grounded component is refused (Float it first), and nothing was sent", not refused["ok"] and str(refused["error"]).contains("Float it first") and tool.stat_requests == before_requests)

	# --- O7: a MANUAL mate of the grounded component to the assembly's own Origin is refused up front too, and nothing is sent
	tool.set_active(true)
	tool.mate_type = "coincident"
	var g_picked: bool = tool.pick_origin_item(owner_id, str(g_ref["occurrence_id"]), "XY", str(grounded.name), grounded) and tool.pick_origin_item(owner_id, "", "XY", "Assembly origin")
	var mates_before: int = tool.mates.size()
	var before_manual: int = tool.stat_requests
	var manual: Dictionary = await tool.create_mate()
	check("O7: the grounded component's XY plane against the assembly's is refused in Mate to origin's words, nothing sent, no mate stored (%s)" % str(manual.get("error", "")),
		g_picked and not manual["ok"] and str(manual["error"]).contains("Float it first") and tool.stat_requests == before_manual and tool.mates.size() == mates_before)
	tool.set_active(false)

	# --- O7: the real backend lists origin.mates, so the World tree keeps its Mate to origin button
	var win = main._assembly_tree_window
	win.forget_backend_features()
	await win._ask_origin_mates()
	check("O7: the real backend's /health lists origin.mates (the tree window read it: %d)" % win.origin_mates_known(), win.origin_mates_known() == 1)

	# --- Mate to origin (the component first moved well away: the mate has something to do)
	free.position = Vector3(25.0, 10.0, 5.0) # mm, under the assembly root
	check("the component stands off the origin before it", free.position.length() > 20.0)
	var made: Dictionary = await tool.mate_to_origin(owner_id, occ_id, label)
	check("Mate to origin is made: three mates came back (%s)" % str(made.get("error", "")), made["ok"] and (made["mates"] as Array).size() == 3)
	var planes: Array = []
	for m in made["mates"]:
		planes.append(str(m.get("type", "")))
	check("...three coincident mates", planes == ["coincident", "coincident", "coincident"])
	await tool.refresh_mates(owner_id)
	var fixed_planes: Array = []
	for m in tool.mates:
		for r in m["references"]:
			if str(r.get("occurrence_id", "x")) == "" and r.get("plane_ref") is Dictionary and r["plane_ref"].get("fixed_plane") != null:
				fixed_planes.append(str(r["plane_ref"]["fixed_plane"]))
	fixed_planes.sort()
	check("the mates are listed, each to one of the root's own Origin planes (occurrence_id \"\", fixed_plane XY / XZ / YZ)", fixed_planes == ["XY", "XZ", "YZ"], " %s" % str(fixed_planes))
	var status: Dictionary = await tool._api_request(HTTPClient.METHOD_GET, "/parts/%s/constraint-status" % owner_id, null)
	var entry: Dictionary = (status["json"] as Dictionary).get(occ_id, {}) if status["ok"] else {}
	check("the backend reads the component fully constrained, DOF 0", str(entry.get("status", "")) == "fully_constrained" and int(entry.get("dof", -1)) == 0, " %s" % str(entry))
	await frames(5)
	var at: Vector3 = free.position
	check("its node is at the assembly origin (the pose the solve adopted: within 0.01 mm)", at.length() < 0.01, " %s" % str(at))
	check("...and turned to the assembly's axes", free.basis.orthonormalized().is_equal_approx(Basis.IDENTITY) or free.basis.orthonormalized().x.abs().is_equal_approx(Vector3(1, 0, 0)), " %s" % str(free.basis))

	# --- a second time is refused in words
	var again: Dictionary = await tool.mate_to_origin(owner_id, occ_id, label)
	check("a second Mate to origin is refused: it says it is already mated", not again["ok"] and str(again["error"]).contains("already mated"), " %s" % str(again["error"]))

	# --- the lit mate: the plane_ref of an Origin plane is said to be skipped
	if tool.mates.is_empty():
		check("a stored Origin-plane mate to light (the mates were listed)", false)
	else:
		var hl: Dictionary = tool.get_script().highlight_for(tool.mates[0], get_nodes_in_group("grabbable_parts"))
		check("a stored Origin-plane mate lights nothing in 3D and says it skipped an Origin plane (planes are picked from the tree rows)", (hl["skipped"] as Array).has("an Origin plane") and (hl["origins"] as Array).is_empty())

	# --- an Origin-to-Origin mate from picks, on another component
	var other: Node3D = null
	for node in candidates:
		if node != free and node != grounded:
			other = node
	if other == null:
		await tool.set_occurrence_fixed(owner_id, str(g_ref["occurrence_id"]), false, str(grounded.name), false)
		other = grounded
	if true:
		var o_ref: Dictionary = tool.MeshIdentity.occurrence_ref_for(other)
		tool.set_active(true)
		tool.mate_type = "coincident"
		var a: bool = tool.pick_origin_item(owner_id, str(o_ref["occurrence_id"]), "XY", str(other.name), other)
		var b: bool = tool.pick_origin_item(owner_id, "", "XY", "Assembly origin")
		check("the component's XY plane and the assembly's XY plane are picked", a and b and tool.can_create())
		var created: Dictionary = await tool.create_mate()
		check("the mate is made (%s)" % str(created.get("error", "")), created["ok"])
		tool.set_active(false)
		await tool.refresh_mates(owner_id)
		var last: Dictionary = tool.mates.back()
		var refs: Array = last["references"]
		check("it is listed with plane_ref fixed_plane XY on the occurrence and on the root (occurrence_id \"\")", refs.size() == 2 and refs[0].get("plane_ref", {}).get("fixed_plane") == "XY" and refs[1].get("plane_ref", {}).get("fixed_plane") == "XY" and [str(refs[0]["occurrence_id"]), str(refs[1]["occurrence_id"])].has(""), " %s" % str(refs))
	quit()
