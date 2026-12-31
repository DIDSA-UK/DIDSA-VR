extends "res://scripts/design_table/features/feature_tool.gd"
## Fabrication: members with a section along the lines of sketches and the straight edges of the part, joined where they meet. The tile only opens it: the frame is
## worked on by fabrication/table_frame.gd until Done, as a 3D sketch is by its own session, because every pull is a change the server makes at once.

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")


func _init() -> void:
	id = "fabrication"


func on_activated(ed) -> void:
	if ed.get("frame") != null:
		ed.frame.start()


func edits_in_tool() -> bool:
	return true # (table_build.gd sends its Edit to the frame itself)


func edits_row(row: Dictionary) -> bool:
	return row.get("state") is Dictionary


func summary(f: Dictionary, _features: Array) -> String:
	if not f.get("state") is Dictionary:
		return "can not be shown here"
	var state := FrameState.new(f["state"])
	var n := state.members().size()
	var names := {}
	for s in state.sections():
		names[str(s["section"].get("name", ""))] = true
	var text := "1 member" if n == 1 else "%d members" % n
	return text + (", " + ", ".join(names.keys().slice(0, 2)) if not names.is_empty() else "") + (" and more" if names.size() > 2 else "")
