extends SceneTree
## The frame's rules on the table (scripts/design_table/fabrication/: state, lines, layout, sections, cut list, run and calls) against the answers of a real server that
## the flat app's tests have (tests/fixtures/fabrication/, copied from DIDSA-CAD client/test/fabrication/fixtures/), as those tests do.
## Run: "$GODOT" --headless --path . --script res://tests/fabrication_logic.gd

const FrameState := preload("res://scripts/design_table/fabrication/frame_state.gd")
const FrameLines := preload("res://scripts/design_table/fabrication/frame_lines.gd")
const FrameLayout := preload("res://scripts/design_table/fabrication/frame_layout.gd")
const Sections := preload("res://scripts/design_table/fabrication/sections.gd")
const Store := preload("res://scripts/design_table/fabrication/section_store.gd")
const CutList := preload("res://scripts/design_table/fabrication/cut_list.gd")
const FrameApi := preload("res://scripts/design_table/fabrication/frame_api.gd")
const Run := preload("res://scripts/design_table/fabrication/frame_run.gd")
const Fake := preload("res://tests/helpers/fake_frames.gd")

signal _gate

var recorded: Dictionary
var real_frames: Dictionary
var catalogue: Sections
var tube: Dictionary
var flat: Dictionary
var _made := 0


func _init() -> void:
	recorded = Fake.fixture("answers")
	real_frames = Fake.fixture("frames")
	catalogue = Sections.new(Fake.fixture("sections"))
	tube = _section("shs_cold", "SHS 50x50x3")
	flat = _section("flat", "Flat 50x3")
	_go.call_deferred()


func _go() -> void:
	_state()
	_choices()
	_made_again()
	_lines()
	_layout()
	_sections()
	_cut_list()
	await _calls()
	await _runs()
	await _refusals()
	await _no_answers()
	quit()


func say(label: String, good: bool, got: Variant = null) -> void:
	print("SMOKE %s: %s" % [label, "true" if good else "false (got %s)" % str(got)])


func same(label: String, got: Variant, want: Variant) -> void:
	say(label, FrameState.same_json(got, want), got)


func _section(family: String, size: String) -> Dictionary:
	var f := catalogue.family(family)
	return catalogue.choice(f, f["sizes"][f["sizes"].find_custom(func(s: Dictionary) -> bool: return s["name"] == size)])


func _id() -> String:
	_made += 1
	return "src-%d" % _made


func line(id: String, sketch := "sk", sketch_id := "") -> Dictionary:
	return FrameLines.of_curve({"entity_type": "line", "entity_id": id, "sketch_feature_id": sketch, "sketch_id": sketch_id, "in_3d": sketch_id == "", "points": PackedVector3Array([Vector3.ZERO, Vector3.ONE])})


func of(s: FrameState) -> Array:
	## "line section" of every source; a whole sketch with what it leaves out.
	return s.sources().map(func(x: Dictionary) -> String:
		var whole := FrameState.whole_sketch_of(x)
		return "%s %s" % [FrameState.source_line_key(x) if whole == "" else "%s-%s" % [whole, FrameState.excepted(x)], x["section"]])


func empty() -> FrameState:
	_made = 0
	return FrameState.new()


func _state() -> void:
	for name in ["one", "two", "lost"]:
		var a: Dictionary = recorded[name]
		var s := FrameState.new(a["state"])
		same("state %s goes back as it came" % name, JSON.parse_string(JSON.stringify(s.json)), a["state"])
		say("members of %s have their choices and bodies" % name, a["members"].all(func(m: Dictionary) -> bool: return s.members().has(m["id"]) and m["body_id"] == "%s#%s" % [a["id"], m["id"]]))
	var one := FrameState.new(recorded["one"]["state"])
	same("a section made here is the stored one", tube, FrameState.choice_of_section(one.sections()[0]))
	same("so a line in it makes no second section", one.with_lines([line("new")], tube, _id).sections().size(), 1)
	var newer: Dictionary = recorded["one"]["state"].duplicate(true)
	newer["finish"] = "zinc"
	newer["joints"] = [{"ends": ["a", "b"], "glue": true}]
	newer["sources"][0]["note"] = "mine"
	newer["sections"][0]["colour"] = "red"
	same("what a newer server adds stays", FrameState.new(newer).with_lines([line("x")], flat, _id).without_line(line("x")).json, newer)
	var ref: Dictionary = one.sources()[0]["line"]
	same("a member id is the server's", FrameState.member_id("%s/%s" % [ref["sketch_3d_feature_id"], ref["sketch_3d_line_id"]]), recorded["one"]["members"][0]["id"])

	var two := empty().with_lines([line("a"), line("b"), line("a")], tube, _id)
	same("a line comes in once", of(two), ["sk/a s1", "sk/b s1"])
	say("and keeps its section", two.with_lines([line("a")], flat, _id) == two)
	var chosen := two.with_members([line("a")["member"], line("b")["member"]], func(_i: String, _w: Dictionary) -> Dictionary: return {"turn": 90.0})
	var out := chosen.without_line(line("a"))
	same("out with what was chosen for it", [of(out), out.members().keys()], [["sk/b s1"], [line("b")["member"]]])
	var none := out.without_line(line("b"))
	say("nothing left, and no section", none.is_empty() and none.sections().is_empty())
	var mixed := empty().with_lines([FrameLines.of_edge("box", 3), line("a", "sk", "k")], tube, _id)
	same("an edge and a line of a 2D sketch", of(mixed), ["edge:box/3 s1", "k/a s1"])
	same("which are taken", [FrameLines.of_edge("box", 3), FrameLines.of_edge("box", 4), line("a", "sk", "k"), line("a")].map(mixed.takes), [true, false, true, false])
	same("the member of an edge goes by its source", mixed.member_of_line(FrameLines.of_edge("box", 3)), FrameState.member_id("src-1"))
	same("an edge goes out", of(mixed.without_line(FrameLines.of_edge("box", 3))), ["k/a s1"])
	var other := empty().with_lines([line("a")], tube, _id).with_lines([line("b")], flat, _id)
	same("the next lines get another section", of(other), ["sk/a s1", "sk/b s2"])
	same("a free key is given again, one in use never", of(other.without_line(line("a")).with_lines([line("c")], tube, _id)), ["sk/b s2", "sk/c s1"])

	var whole := other.with_whole_sketch("sk", "", tube, _id)
	same("a whole sketch takes over its lines of the same section", of(whole), ["sk-[] s1", "sk/b s2"])
	say("and those drawn later", whole.takes(line("drawn later")))
	whole = empty().with_whole_sketch("sk", "", tube, _id)
	var left := whole.without_line(line("a"))
	same("a line taken out is an exception", [of(left), left.takes(line("a"))], [["sk-[\"a\"] s1"], false])
	say("it comes back as part of it", left.with_lines([line("a")], tube, _id).same(whole))
	same("or in another section", of(left.with_lines([line("a")], flat, _id)), ["sk-[\"a\"] s1", "sk/a s2"])
	say("Whole sketch again fills it", left.with_whole_sketch("sk", "", tube, _id).same(whole))
	same("or in another section", of(left.with_whole_sketch("sk", "", flat, _id)), ["sk-[\"a\"] s1", "sk/a s2"])
	var of_flat := empty().with_lines([line("a", "f", "k"), FrameLines.of_edge("box", 1)], flat, _id).with_whole_sketch("f", "k", tube, _id)
	same("a 2D sketch whole", of(of_flat), ["f-[] s2", "k/a s1", "edge:box/1 s1"])
	same("goes out with its own lines", of(of_flat.without_sketch("f", "k")), ["edge:box/1 s1"])
	var lost := FrameLayout.new(recorded["lost"])
	same("a lost line is told with its reason", lost.lost_sources(), {"src-3": "line_missing"})
	same("and can be taken out", lost.state.without_source("src-3").sources().map(func(s: Dictionary) -> String: return s["id"]), ["src-2"])


func _made_again() -> void:
	## Redo makes a sketch again, with another id: what is still to be done again names the members by the new one.
	var end := func(sketch: String, l: String) -> String: return FrameState.member_id(sketch + "/" + l)
	var stack := func(sketch: String) -> Array:
		return [{"kind": "create", "type": "fabrication", "body": {"state": {"sources": [{"id": "s1", "sketch_feature_id": sketch}], "members": {end.call(sketch, "l1"): {"turn": 90.0}},
				"joints": [{"ends": [end.call(sketch, "l1") + ":p", end.call(sketch, "l2") + ":p"], "order": [end.call(sketch, "l2")]}]}}},
				{"kind": "create", "type": "fillet", "body": {"edge_refs": [{"body_id": "frame-1#" + end.call(sketch, "l2"), "index": 3}]}}]
	var body := {"state": {"lines": [{"id": "l1"}, {"id": "l2"}]}}
	var again: Variant = FrameState.members_renamed(stack.call("old"), body, "old", "new")
	var want: Array = stack.call("new")
	want[0]["body"]["state"]["sources"][0]["sketch_feature_id"] = "old" # (the ids of features themselves are the table's)
	same("the members of a sketch that is made again are found by its new id", again, want)
	same("...those of another sketch are left", FrameState.members_renamed(stack.call("other"), body, "old", "new"), stack.call("other"))


func _choices() -> void:
	var three := empty().with_lines([line("a"), line("b"), line("c")], tube, _id)
	var ids := three.sources().map(func(s: Dictionary) -> String: return FrameState.member_id(s["id"]))
	var turned := three.with_members([ids[0], ids[2]], func(_i: String, was: Dictionary) -> Dictionary: return {"turn": fposmod(FrameState.turn_of(was) - 90, 360)})
	same("a turn for several members", ids.map(func(id: String) -> float: return FrameState.turn_of(turned.choice_of(id))), [270, 0, 270])
	var source_of := func(id: String) -> String: return three.sources()[ids.find(id)]["id"]
	var other := three.with_member_sections({ids[1]: flat}, source_of)
	same("a member of another section", FrameState.choice_of_section(other.section_by_key(other.choice_of(ids[1])["section"])), flat)
	var back := other.with_member_sections({ids[1]: tube}, source_of)
	same("its own again needs no choice", [back.choice_of(ids[1])["section"], back.sections().size()], [null, 1])
	var joint := func(kind: String, ends: Array) -> Dictionary: return FrameState.joint_choice(ends, kind)
	var s: FrameState = three.with_joint(joint.call("mitre", ["x:a", "y:b"])).with_joint(joint.call("open", ["x:a", "y:b", "z:a"]))
	same("a choice takes the place of one that names no other end", s.joints().map(func(j: Dictionary) -> String: return j["kind"]), ["open"])
	var two: FrameState = three.with_joint(joint.call("open", ["x:a", "y:b", "z:a"])).with_joint(joint.call("mitre", ["x:a", "y:b"]))
	same("the joint in force is the one the server takes", [two.choice_for(["x:a", "y:b"])["kind"], two.choice_for(["x:a", "y:b", "z:a"])["kind"], two.choice_for(["x:a", "q:b"])], ["mitre", "open", {}])
	say("the usual way again", two.without_joint(["x:a", "y:b", "z:a"]).joints().is_empty())
	var before := three.with_members([ids[0]], func(_i: String, _w: Dictionary) -> Dictionary: return {"turn": 90.0})
	var after := before.with_members([ids[0]], func(_i: String, _w: Dictionary) -> Dictionary: return {"mirror": true}).with_joint(joint.call("open", ["x:a", "y:b"])).with_gap(2)
	var now := before.without_source("src-3").with_members([ids[0]], func(_i: String, _w: Dictionary) -> Dictionary: return {"turn": 180.0})
	var both := now.with_changes(before, after)
	same("changes go on top of what another change made", [both.sources().size(), both.choice_of(ids[0])["turn"], both.choice_of(ids[0])["mirror"], both.joints()[0]["kind"], both.gap()], [2, 180, true, "open", 2])
	say("and back", both.with_changes(after, before).joints().is_empty())


func _lines() -> void:
	var curve := func(id: String, type := "line", helper := false) -> Dictionary: return {"entity_type": type, "entity_id": id, "sketch_feature_id": "sk", "sketch_id": "k", "construction": helper, "points": PackedVector3Array([Vector3.ZERO, Vector3(1, 0, 0)])}
	var view := FrameLines.new([curve.call("a"), curve.call("b", "line", true), curve.call("c", "arc"), curve.call("d", "circle")])
	same("only plain lines are members", view.lines.map(func(l: Dictionary) -> String: return l["line_id"]), ["a"])
	same("and why the others are not", ["b", "c", "d"].map(func(id: String) -> String: return FrameLines.why_not(curve.call(id, {"b": "line", "c": "arc", "d": "circle"}[id], id == "b"))),
			["A construction line can not be a member", "An arc can not be a member: members are straight", "A curve can not be a member: members are straight"])
	same("a member finds its line", view.of_member(FrameState.member_id("sk/a"))["line_id"], "a")
	same("the sketches in view", view.sketches(), [["sk", "k"]])


func _layout() -> void:
	var table: Dictionary = real_frames["table"]
	var ids := _ids("table")
	var layout := FrameLayout.new(table)
	var corner: Dictionary = table["joints"].filter(func(j: Dictionary) -> bool: return FrameLayout.members_of(j).has(ids["ae"]))[0]
	var like := layout.like(corner)
	same("a table: the other three corners are alike", like.size(), 3)
	var good := true
	for one in like:
		var m := {}
		for e in one["ends"]:
			m[FrameState.member_of_end(e)] = FrameState.member_of_end(one["ends"][e])
		good = good and [ids["bf"], ids["cg"], ids["dh"]].has(m[ids["ae"]]) and [ids["ef"], ids["gh"]].has(m[ids["ef"]]) and [ids["fg"], ids["he"]].has(m[ids["he"]])
	say("upright to upright and long rail to long rail", good)
	var order: Array = corner["order"].duplicate()
	order.reverse()
	var state := FrameLayout.apply(layout.state, FrameState.joint_choice(corner["ends"], "through", order, null, 2.0), like)
	say("a choice is made for all of them with their own ends and order", state.joints().size() == 4 and table["joints"].all(func(j: Dictionary) -> bool:
		var c := state.choice_for(j["ends"])
		return FrameLayout.same_ends(c["ends"], j["ends"]) and c["order"].all(FrameLayout.members_of(j).has) and c["gap"] == 2.0))
	var last := state.joints().map(func(j: Dictionary) -> String: return j["order"][-1])
	say("last in the order: the same member of each", last.all((["ae", "bf", "cg", "dh"] if last.has(ids["ae"]) else ids.keys()).map(func(k: String) -> String: return ids[k]).has))

	var cage: Dictionary = real_frames["cage"]
	var cage_ids := _ids("cage")
	layout = FrameLayout.new(cage)
	same("a cage: the other seven, above and below", cage["joints"].map(func(j: Dictionary) -> int: return layout.like(j).size()), [7, 7, 7, 7, 7, 7, 7, 7])
	var small: Dictionary = {"section": layout.state.sections()[0]["section"].duplicate(), "material": null}
	small["section"]["name"] = "SHS 40x40x3"
	var other := layout.state.with_member_sections({cage_ids["ae"]: small}, func(_id: String) -> String: return "all")
	var changed := cage.duplicate(true)
	changed["state"] = other.json
	for m in changed["members"]:
		if m["id"] == cage_ids["ae"]:
			m["section"] = other.choice_of(m["id"])["section"]
	layout = FrameLayout.new(changed)
	same("another section is not alike", changed["joints"].map(func(j: Dictionary) -> int: return layout.like(j).size() + (4 if FrameLayout.members_of(j).has(cage_ids["ae"]) else 0)), [5, 5, 5, 5, 5, 5, 5, 5])
	var leaning := []
	for mm in [8.0, 20.0]:
		var bent := cage.duplicate(true)
		for m in bent["members"]:
			if m["id"] == cage_ids["ae"]:
				m["end"] = [mm, 700.0, 0.0]
		var far: Dictionary = bent["joints"].filter(func(j: Dictionary) -> bool: return not FrameLayout.members_of(j).has(cage_ids["ae"]))[0]
		leaning.append(FrameLayout.new(bent).like(far).size())
	same("an angle that is out by more than a degree is not alike", leaning, [7, 5])

	layout = FrameLayout.new(table)
	same("members in words", [layout.member_words(ids["ae"]), layout.member_words(ids["ef"])], ["SHS 50x50x3, upright", "SHS 50x50x3, level, along x"])
	var two := {"ends": [ids["ae"] + ":b", ids["ef"] + ":a"], "at": [0, 700, 0], "kind": "through", "gap": 0.0}
	same("the ways are called by what they do there", [layout.kind_words(two, "through", [ids["ae"], ids["ef"]]), layout.kind_words(two, "through", [ids["ef"], ids["ae"]]), layout.kind_words(two, "mitre"), layout.kind_words(two, "bend"),
			layout.in_line(two)], ["Upright runs through", "Level runs through", "Mitre", "Bent", false])
	same("which way a line runs", [Vector3(1, 0, 1), Vector3(1, 1, 0), Vector3(0, 0, -3)].map(FrameLayout.way_words), ["Level", "Sloping", "Level, along Z"])
	var done: Dictionary = real_frames["changed"]
	same("the server makes the corner as it was asked to", [done["joints"].map(func(j: Dictionary) -> bool: return j["chosen"]), done["joints"][0]["order"]], [[true, false, false, false], done["state"]["joints"][0]["order"]])

	var piece := {"state": {}, "members": [{"id": "p", "line_ids": ["p", "q", "r"], "start": [0, 0, 0], "end": [1, 0, 0]}], "joints": [{"ends": ["p:b", "q:b"], "kind": "bend"}, {"ends": ["q:a", "r:a"], "kind": "bend"}]}
	same("the lines of a bent piece, and which run against it", FrameLayout.new(piece).along_piece("p"), {"p": false, "q": true, "r": false})


func _ids(sketch: String) -> Dictionary:
	var of_sketch: Dictionary = real_frames[sketch + "_sketch"]
	var out := {}
	for l in of_sketch["state"]["lines"]:
		out[l["id"]] = FrameState.member_id("%s/%s" % [of_sketch["id"], l["id"]])
	return out


func _sections() -> void:
	var common: Array = Sections.common_first(catalogue.family("shs_cold")).map(func(s: Dictionary) -> bool: return s["common"])
	same("the common sizes come first", common.find(false), 5)
	same("and in a family", Sections.common_first(catalogue.family("ipe"))[0]["name"], "IPE 80")
	say("materials are those the family is sold in", catalogue.materials_of(catalogue.family("ss_shs")).all(func(m: Dictionary) -> bool: return m["material_id"].contains("stainless")))
	same("the metal of a family", [Sections.metal_of(catalogue.family("shs_cold")), Sections.metal_of(catalogue.family("ss_shs"))], ["Steel", "Stainless steel"])
	var sizes: Array = catalogue.family("shs_cold")["sizes"]
	var at := sizes.find_custom(func(s: Dictionary) -> bool: return s["name"] == "SHS 50x50x3")
	same("the next size, and back", [catalogue.next_size(tube, 1)["section"]["name"], catalogue.next_size(catalogue.next_size(tube, 1), -1)], [sizes[at + 1]["name"], tube])
	var typed := tube.duplicate(true)
	typed["section"]["dims"]["t"] = 2.7
	same("a changed section has none", catalogue.next_size(typed, 1), {})
	same("nor the last one", catalogue.next_size(catalogue.choice(catalogue.family("shs_cold"), sizes[-1]), 1), {})
	same("numbers without needless zeros", [50.0, 2.6, 12.125, 0.0, 100.0].map(Sections.mm_text), ["50", "2.6", "12.125", "0", "100"])
	same("the walls in words", Sections.walls_text(tube["section"]["dims"]), "t = 3   r = 6")

	var outline: Dictionary = recorded["outline"]
	var corners := Sections.corners(outline)
	same("the corners of a tube are those it had without its round ones", corners.size(), 8)
	say("outside and in", corners.any(func(c: Vector2) -> bool: return c.is_equal_approx(Vector2(-25, -25))) and corners.any(func(c: Vector2) -> bool: return c.is_equal_approx(Vector2(22, 22))))
	var places := Sections.places(outline)
	same("nine points and the four corners inside", places.size(), 13)
	var inner: Dictionary = places.filter(func(p: Dictionary) -> bool: return p["at"].is_equal_approx(Vector2(22, 22)))[0]
	say("a corner is the middle and a shift", inner["anchor"] == 5 and inner["shift"].is_equal_approx(Vector2(-22, -22)))
	same("none for several sections", Sections.places(outline, false).size(), 9)
	var angle: Dictionary = real_frames["angle_outline"]
	say("an angle has its centroid", Sections.places(angle).any(func(p: Dictionary) -> bool: return str(p["anchor"]) == "centroid"))
	var arc := Sections.arc_points(Vector2(1, 0), Vector2(0, 1), Vector2(-1, 0))
	say("an arc goes over its middle", arc.size() == 13 and arc[6].is_equal_approx(Vector2(0, 1)) and arc[12].is_equal_approx(Vector2(-1, 0)))
	arc = Sections.arc_points(Vector2(1, 0), Vector2(0, -1), Vector2(-1, 0))
	say("the other way round too", arc[6].is_equal_approx(Vector2(0, -1)))
	var own := Sections.outline_of_own({"outline": {"loops": [[{"start": [0, 0], "end": [40, 0], "mid": null}, {"start": [40, 0], "end": [40, 20], "mid": null}, {"start": [40, 20], "end": [0, 0], "mid": null}]], "origin": [5, 5]}})
	say("an own section has its points from its box, and its origin", Sections.anchor_at(own, 5) == Vector2(20, 10) and Sections.anchor_at(own, 1) == Vector2(0, 20) and Sections.anchor_at(own, "origin") == Vector2(5, 5))
	say("and a corner of it goes by its middle", Sections.places({"loops": [[{"start": [0, 0], "end": [40, 0], "mid": null}, {"start": [40, 0], "end": [30, 20], "mid": null}, {"start": [30, 20], "end": [0, 0], "mid": null}]], "anchors": {"5": [20, 10]}}).any(func(p: Dictionary) -> bool: return p["shift"] == Vector2(-10, -10)))

	DirAccess.remove_absolute(ProjectSettings.globalize_path(Store.path()))
	var store: Store = Store.read()
	for i in 10:
		store.used(catalogue.choice(catalogue.family("shs_cold"), sizes[i]))
	store.used(tube)
	store.set_favourite(flat, true)
	store.set_buying("kerf_mm", 2.5)
	store.set_lengths("IPE 100", [6100.0, 12100.0])
	store = Store.read()
	same("the last eight sections are kept, the newest first", [store.recent.size(), store.recent[0], store.is_favourite(flat), store.is_favourite(tube)], [8, tube, true, false])
	same("and how bars are bought", store.buying, {"stock_mm": 6000, "by_section": {"IPE 100": [6100, 12100]}, "kerf_mm": 2.5, "trim_mm": 0})
	store.set_lengths("IPE 100", [])
	say("none takes its own lengths away", store.buying["by_section"].is_empty())
	FileAccess.open(Store.path(), FileAccess.WRITE).store_string("{\"recent\": [3, {}], \"buying\": {\"stock_mm\": \"x\", \"kerf_mm\": -2}")
	same("a damaged file does no harm", Store.read().buying, Store.USUAL)
	FileAccess.open(Store.path(), FileAccess.WRITE).store_string("{\"recent\": [3, {}], \"buying\": {\"stock_mm\": \"x\", \"kerf_mm\": -2, \"trim_mm\": 5}}")
	same("nor one with nonsense in it", [Store.read().recent, Store.read().buying], [[], {"stock_mm": 6000, "by_section": {}, "kerf_mm": 3, "trim_mm": 5}])
	DirAccess.remove_absolute(ProjectSettings.globalize_path(Store.path()))
	same("lengths as they are typed", ["6100, 7500", "7500 6100;6100", "6100,7500", "6000,5", "", "6 m", "-5"].map(Store.read_lengths), [[6100, 7500], [6100, 7500], [6100, 7500], [6000.5], [], [], []])


func _cut_list() -> void:
	var list := CutList.new(real_frames["cut_list"])
	same("the cut list of a table", list.items().map(func(i: Dictionary) -> Array: return [i["item"], i["quantity"], i["length_mm"]]), [[1, 2, 1150], [2, 4, 725], [3, 2, 550]])
	same("its ends in words", CutList.ends_words(list.items()[0]), "both ends square")
	say("its totals", list.piece_count() == 8 and list.totals_words().begins_with("8 pieces  ·  6.30 m  ·  "), list.totals_words())
	say("and its bars", list.bars_words().begins_with("2 bars"), list.bars_words())
	say("each in words", CutList.bar_words(list.bars()[0]).begins_with("1 × 6000 mm: "), CutList.bar_words(list.bars()[0]))
	same("a body that a later cut made is still that member", list.item_of(str(list.items()[1]["body_ids"][0]) + "#0")["item"], 2)
	same("another body is none", list.item_of("other#1"), {})
	same("what is too long for a bar", CutList.new(real_frames["cut_list_short"]).too_long()[0]["item"], 1)
	same("ends in words", [["square", 0.0], ["mitre", 45.0], ["mitre", 22.5], ["cope", 0.0], ["compound", 12.0]].map(func(e: Array) -> String: return CutList.end_words({"cut": e[0], "angle_deg": e[1]})), ["square", "45° mitre", "22.5° mitre", "cope", "12°, several cuts"])


# --- The run -----------------------------------------------------------------------------------

class Bench:
	extends RefCounted
	var server := Fake.new()
	var run: Run
	var made: Array = []
	var drawn := [0]
	var tube: Dictionary
	var _ids := [0]

	func _init(with: Dictionary, edit := {}, on: Fake = null) -> void:
		tube = with
		if on != null:
			server = on
		run = Run.new(FrameApi.new(server), "p", tube, edit)
		run.new_id = func() -> String:
			_ids[0] += 1
			return "src-%d" % _ids[0]
		run.made.connect(func(id: String) -> void: made.append(id))
		run.taken.connect(func() -> void: drawn[0] += 1)

	func line(id: String, sketch := "sk") -> Dictionary:
		return FrameLines.of_curve({"entity_type": "line", "entity_id": id, "sketch_feature_id": sketch, "sketch_id": "", "in_3d": true, "points": PackedVector3Array([Vector3.ZERO, Vector3.ONE])})

	func tap(id: String) -> void:
		var l := line(id)
		run.change(run.state.without_line(l) if run.state.takes(l) else run.state.with_lines([l], tube, run.new_id))

	func turn(by: float, step: Variant = null) -> void:
		run.change(run.state.with_members([line("a")["member"]], func(_i: String, was: Dictionary) -> Dictionary: return {"turn": FrameState.turn_of(was) + by}), step)

	func turned() -> float:
		return FrameState.turn_of(run.state.choice_of(line("a")["member"]))

	static func names(state: FrameState) -> Array:
		return state.sources().map(func(s: Dictionary) -> String: return s["line"]["sketch_3d_line_id"] if s.get("line") != null else "whole")

	func wanted() -> Array:
		return names(run.state)

	func stored() -> Array:
		return names(FrameState.new(server.frames.values()[0])) if not server.frames.is_empty() else ["no frame"]


func _wait(_call: String) -> Variant:
	await _gate
	return null


func _once(b: Bench, for_call: String, answer: Dictionary, wait := false) -> void:
	## The first call that begins with `for_call` gets this answer, once the gate opens.
	b.server.before = func(call: String) -> Variant:
		if not call.begins_with(for_call):
			return null
		b.server.before = Callable()
		if wait:
			await _gate
		return answer


func _calls() -> void:
	var words := func(detail: Variant, code := 422) -> Dictionary: return FrameApi.read_answer(Fake.refusal(detail, code))
	same("the server's reason is told", [words.call({"type": "invalid_section", "reason": "The wall is too thick."})["words"], words.call({"type": "not_a_straight_line", "source_id": "s"})["words"]], ["The wall is too thick.", "A member needs a straight line"])
	say("a refusal saved nothing", not words.call({"type": "no_lines"})["unsure"] and words.call({"type": "no_lines"})["refused"]["type"] == "no_lines")
	say("another error may have been done all the same", words.call("Oops", 500)["unsure"] and words.call("Oops", 500)["words"] == "Server returned 500: Oops")
	same("no server", FrameApi.read_answer(Fake.new().no_answer)["words"], "The server can not be reached")
	var api := FrameApi.new(Fake.new())
	say("the sections are asked for once", (await api.sections())["value"] == (await api.sections())["value"])


func _runs() -> void:
	var b := Bench.new(tube)
	b.tap("a")
	b.tap("b")
	b.tap("a")
	same("the first line makes the feature, the next ones change it", [b.server.calls, b.stored(), b.made, b.drawn[0], b.run.answer["members"].size()], [["create 1", "state 2", "state 1"], ["b"], ["frame-1"], 3, 1])
	say("Done asks for nothing more", await b.run.finish() and b.server.calls.size() == 3)

	b = Bench.new(tube)
	b.server.before = _wait
	for l in ["a", "b", "c", "b", "d"]:
		b.tap(l)
	same("what is chosen shows at once", b.wanted(), ["a", "c", "d"])
	b.server.before = Callable()
	_gate.emit()
	await b.run.settled()
	same("and goes in one change, the newest wins", [b.server.calls, b.stored(), b.wanted()], [["create 1", "state 3"], ["a", "c", "d"], ["a", "c", "d"]])

	b = Bench.new(tube)
	b.server.before = _wait
	b.tap("a")
	b.tap("b")
	b.server.before = Callable()
	_gate.emit.call_deferred()
	say("Done during a call waits for what was chosen last", await b.run.finish() and b.stored() == ["a", "b"])

	b = Bench.new(tube)
	b.tap("a")
	b.tap("a")
	say("an empty frame is a frame", b.run.state.is_empty() and b.server.frames.size() == 1)
	b.run.undo()
	same("Undo", b.stored(), ["a"])
	b.run.undo()
	say("and again", b.stored() == [] and not b.run.can_undo())
	b.run.redo()
	b.tap("b")
	say("Redo, until something else is done", b.stored() == ["a", "b"] and not b.run.can_redo())
	b = Bench.new(tube)
	b.tap("a")
	b.tap("a")
	say("Done with an empty frame takes it away", await b.run.finish() and b.server.frames.is_empty())
	say("and with none does nothing", await Bench.new(tube).run.finish())

	b = Bench.new(tube)
	b.server.before = _wait
	b.tap("a")
	b.tap("b")
	b.server.before = Callable()
	_gate.emit.call_deferred()
	say("Cancel of a new frame deletes it", await b.run.cancel() and b.server.calls == ["create 1", "delete"] and b.server.frames.is_empty(), b.server.calls)

	b = Bench.new(tube)
	b.tap("a")
	await b.run.finish()
	var was := b.server.feature("frame-1")
	var again := Bench.new(tube, was, b.server)
	again.tap("a")
	again._ids = [5]
	again.tap("b")
	say("Cancel of an edit puts back what was there", again.run.is_changed() and await again.run.cancel() and FrameState.new(b.server.frames["frame-1"]).same(FrameState.new(was["state"])))
	b.server.calls.clear()
	say("and does nothing when nothing changed", await Bench.new(tube, was, b.server).run.cancel() and b.server.calls.is_empty())

	b = Bench.new(tube)
	b.tap("a")
	for i in 3:
		b.turn(5, "turn")
	b.turn(90)
	var turns := [b.turned()]
	b.run.undo()
	turns.append(b.turned())
	b.run.undo()
	turns.append(b.turned())
	b.run.redo()
	b.turn(5, "turn")
	b.run.undo()
	turns.append(b.turned())
	same("steps of one number are undone together", turns, [105, 15, 0, 15])

	b = Bench.new(tube)
	for l in ["a", "b", "c"]:
		b.tap(l)
	var ids := ["a", "b"].map(func(l: String) -> String: return b.line(l)["member"])
	b.run.set_focus({"members": ids})
	b.tap("a")
	var seen := [b.run.focus]
	b.tap("b")
	same("the open panel goes with its member", seen + [b.run.focus], [{"members": [ids[1]]}, {}])
	b = Bench.new(tube)
	var end := func(l: String, side: String) -> String: return "%s:%s" % [b.line(l)["member"], side]
	b.server.corners = [{"ends": [end.call("a", "b"), end.call("b", "a"), end.call("c", "a")], "at": [0, 0, 0], "kind": "mitre", "order": null}]
	for l in ["a", "b", "c"]:
		b.tap(l)
	b.run.set_focus({"joint": b.run.answer["joints"][0]["ends"]})
	b.tap("c")
	seen = [b.run.focus, b.run.focused_joint().is_empty()]
	b.tap("b")
	same("that of a joint follows it when an end is gone, and goes when it does", seen + [b.run.focus], [{"joint": [end.call("a", "b"), end.call("b", "a")]}, false, {}])


func _refusals() -> void:
	var good := []
	for detail in [{"type": "not_a_straight_line", "source_id": "src-2"}, {"type": "fabrication_failed"}]:
		for out_again in [true, false]:
			var b := Bench.new(tube)
			b.tap("a")
			_once(b, "state 2", Fake.refusal(detail), true)
			b.tap("bad")
			if out_again:
				b.tap("bad")
			b.tap("c")
			b.tap("d")
			_gate.emit()
			await b.run.settled()
			good.append(b.stored() == ["a", "c", "d"] and b.wanted() == ["a", "c", "d"])
	same("a refusal takes nothing that was chosen after it", good, [true, true, true, true])

	var b := Bench.new(tube)
	b.tap("a")
	_once(b, "state", Fake.refusal({"type": "fabrication_failed"}))
	b.run.change(b.run.state.with_whole_sketch("sk", "", tube, b.run.new_id))
	same("a whole sketch that is refused leaves the lines it took over", b.wanted(), ["a"])
	for undo_it in [true, false]:
		b = Bench.new(tube)
		b.tap("a")
		_once(b, "state", Fake.refusal({"type": "fabrication_failed"}), true)
		b.run.change(b.run.state.with_whole_sketch("sk", "", tube, b.run.new_id))
		if undo_it:
			b.run.undo()
		else:
			b.run.change(b.run.state.with_lines([b.line("c", "other")], flat, b.run.new_id))
		_gate.emit()
		await b.run.settled()
		say("and nothing after it (%s)" % undo_it, b.stored() == (["a"] if undo_it else ["a", "c"]) and b.wanted() == b.stored() and not b.run.can_redo(), [b.stored(), b.wanted()])
		if not undo_it:
			same("in its own section", FrameState.choice_of_section(b.run.state.section_by_key(b.run.state.sources()[-1]["section"])), flat)
			b.run.undo()
			same("and Undo does not empty the frame", b.wanted(), ["a"])

	b = Bench.new(tube)
	b.tap("a")
	_once(b, "state", Fake.refusal({"type": "fabrication_failed"}), true)
	b.turn(90)
	b.tap("c")
	_gate.emit()
	await b.run.settled()
	var seen := [b.stored(), b.turned(), b.run.error != ""]
	b.run.undo()
	seen.append_array([b.wanted(), b.turned()])
	b.run.undo()
	same("a refused change of a member goes back, and stays out of Undo", seen + [b.wanted()], [["a", "c"], 0, true, ["a"], 0, []])

	b = Bench.new(tube)
	b.tap("a")
	_once(b, "state 2", Fake.refusal({"type": "not_a_straight_line", "source_id": "src-2"}), true)
	b.tap("bad")
	_gate.emit.call_deferred()
	say("Done stays open when the last pull is refused", not await b.run.finish() and b.run.error.contains("straight") and not b.run.closing)
	say("pressed again it goes", await b.run.finish() and b.stored() == ["a"])
	b.run.closing = false
	b.run.undo()
	same("the refused line is out of Undo", b.wanted(), [])

	b = Bench.new(tube)
	b.tap("a")
	b.tap("a")
	b.server.also_go = ["x"]
	say("Done with an empty frame says what else would go", not await b.run.finish() and b.run.error.contains("1 other feature is") and b.server.frames.size() == 1, b.run.error)
	say("and does it when it is asked again", await b.run.finish() and b.server.frames.is_empty())


func _no_answers() -> void:
	var b := Bench.new(tube)
	var none := func(_call: String) -> Dictionary: return b.server.no_answer
	b.server.before = none
	b.tap("a")
	say("without an answer the choice stays", b.run.can_retry and b.wanted() == ["a"] and not await b.run.finish())
	b.server.before = Callable()
	b.run.retry()
	say("and Try again sends it", b.stored() == ["a"] and b.run.error == "")
	b = Bench.new(tube)
	b.server.after = none
	b.tap("a")
	b.server.after = Callable()
	b.tap("b")
	same("a frame that was made but never answered is not made twice", [b.server.frames.size(), b.stored(), b.server.calls, b.made], [1, ["a", "b"], ["create 1", "state 2"], ["frame-1"]])
	b.server.after = none
	b.tap("c")
	b.server.after = Callable()
	b.run.undo()
	same("undone after a call without an answer: the server has it right", b.stored(), ["a", "b"])
	for how in ["finish", "cancel"]:
		b = Bench.new(tube)
		b.server.after = none
		b.tap("a")
		b.server.after = Callable()
		if how == "finish":
			b.run.undo()
		say("nor left behind by %s" % how, await b.run.call(how) and b.server.frames.is_empty())

	# Taking away and putting back.
	b = Bench.new(tube)
	b.tap("a")
	b.tap("a")
	b.server.also_go = ["x"]
	b.server.lost = ["preview"]
	say("when it can not be known what else would go, nothing goes", not await b.run.finish() and b.server.frames.size() == 1 and b.run.error != "" and not b.server.calls.has("delete"))
	b.server.lost = []
	say("...then it is asked", not await b.run.finish() and b.run.error.contains("1 other feature is") and await b.run.finish())
	same("...and what went with it is known", b.run.went, ["frame-1", "x"])

	b = Bench.new(tube)
	b.tap("a")
	b.tap("a")
	b.server.lost = ["delete"]
	say("a frame that was taken away without an answer", not await b.run.finish() and b.server.frames.is_empty())
	b.server.lost = []
	b.tap("b")
	await b.run.settled()
	same("...is made again when the user goes on with it", [b.server.frames.keys(), b.stored(), b.run.feature_id, b.run.went, b.run.error], [["frame-2"], ["b"], "frame-2", ["frame-1"], ""])
	b.tap("b")
	await b.run.settled()
	same("...both are known to be gone when that one goes, too", [await b.run.finish(), b.run.went], [true, ["frame-1", "frame-2"]])

	b = Bench.new(tube)
	b.tap("a")
	b.tap("a")
	b.server.lost = ["delete"]
	await b.run.finish()
	b.server.lost = []
	same("Done once more, with nothing in it, just goes", [await b.run.finish(), b.run.error, b.run.feature_id, b.server.frames.size()], [true, "", "", 0])

	for how in ["cancel", "cancel, unanswered", "undo"]:
		var first := Bench.new(tube)
		first.tap("a")
		first.server.also_go = ["x"]
		var back := Bench.new(tube, first.server.feature("frame-1"), first.server)
		back.run.new_id = func() -> String: return "src-9"
		back.tap("a")
		await back.run.finish() # (it asks)
		first.server.lost = ["delete"]
		await back.run.finish()
		first.server.lost = []
		if how == "undo":
			back.run.undo()
			await back.run.settled()
			say("a frame that was made again is a change, though it is as before", back.run.state.same(back.run.before) and back.run.is_changed() and await back.run.finish())
		else:
			if how != "cancel":
				first.server.after = none
				say("(putting it back is not answered)", not await back.run.cancel())
				first.server.after = Callable()
			say("Cancel makes a frame again that went without an answer (%s)" % how, await back.run.cancel())
		same("...once, as it was, and says what is gone (%s)" % how, [first.server.frames.keys(), first.stored(), back.run.went], [["frame-2"], ["a"], ["frame-1", "x"]])

	b = Bench.new(tube)
	b.tap("a")
	var edit := Bench.new(tube, b.server.feature("frame-1"), b.server)
	edit.tap("c")
	b.server.after = none
	say("an edit that was put back without an answer stays open", not await edit.run.cancel() and edit.wanted() == ["a", "c"] and b.stored() == ["a"])
	b.server.after = Callable()
	say("...and Done sends it again", await edit.run.finish() and b.stored() == ["a", "c"])

	# Deleted by somebody else while it is open here.
	for how in ["finish", "cancel"]:
		b = Bench.new(tube)
		b.tap("a")
		edit = Bench.new(tube, b.server.feature("frame-1"), b.server)
		edit.run.new_id = func() -> String: return "src-9"
		b.server.frames.clear()
		if how == "cancel":
			b.server.before = func(_call: String) -> Dictionary: return b.server.no_answer # (so that the first to hear of it is Cancel)
		edit.tap("c")
		await edit.run.settled()
		b.server.before = Callable()
		say("a frame that somebody else deleted: %s closes it" % how, await edit.run.call(how) and edit.run.went == ["frame-1"], [edit.run.error, edit.run.went])
		if how == "finish":
			same("...made again, with the change", [b.server.frames.keys(), b.stored(), edit.run.feature_id], [["frame-2"], ["a", "c"], "frame-2"])
		else:
			same("...and it stays away", [b.server.frames.size(), edit.run.feature_id], [0, ""])
	# ...where it was, before what came after it.
	b = Bench.new(tube)
	b.tap("a")
	edit = Bench.new(tube, b.server.feature("frame-1"), b.server)
	edit.run.new_id = func() -> String: return "src-9"
	edit.run.after = ["gone", "other"]
	b.server.frames["other"] = b.server.frames["frame-1"].duplicate(true)
	b.server.frames.erase("frame-1")
	edit.tap("c")
	await edit.run.settled()
	same("a frame is made again where it was", b.server.places, ["", "other"])
	# One that was made just now, and its sketch is gone too: it is not asked for again for ever.
	b = Bench.new(tube)
	b.run.change(b.run.state.with_whole_sketch("sk", "", tube, b.run.new_id))
	await b.run.settled()
	b.server.frames.clear()
	var times := [0]
	b.server.before = func(call: String) -> Variant:
		if not call.begins_with("create"):
			return null
		times[0] += 1
		if times[0] > 9:
			b.run.end()
		return Fake.refusal({"type": "line_missing", "source_id": "src-1"})
	b.run.change(b.run.state.with_gap(2.0))
	await b.run.settled()
	same("a new frame whose sketch is gone is refused once, and closes", [times[0], b.run.state.is_empty(), await b.run.finish()], [1, true, true])
	# ...with its sketch, or something else that the server needs to make it again.
	for named in [true, false]:
		b = Bench.new(tube)
		b.run.change(b.run.state.with_whole_sketch("sk", "", tube, b.run.new_id))
		edit = Bench.new(tube, b.server.feature("frame-1"), b.server)
		edit.run.new_id = func() -> String: return "src-9"
		b.server.frames.clear()
		var asked := [0]
		b.server.before = func(call: String) -> Variant:
			if not call.begins_with("create"):
				return null
			asked[0] += 1
			if asked[0] > 9: # (it would go on for ever)
				edit.run.end()
			return Fake.refusal({"type": "line_missing", "source_id": "src-1"}) if named and asked[0] == 1 else (Fake.refusal({"type": "fabrication_failed"}) if not named else null)
		edit.run.change(edit.run.state.with_lines([edit.line("c", "other")], tube, edit.run.new_id))
		await edit.run.settled()
		if named:
			same("a frame that can not be made again with its sketch is made without it", [asked[0], b.stored(), edit.run.error != "", edit.run.can_undo()], [2, ["c"], true, true])
		else:
			same("one that is refused altogether stays open, with the reason", [asked[0], edit.run.error != "", edit.run.can_retry, await edit.run.finish()], [2, true, true, false])
			say("...and Cancel closes it", await edit.run.cancel() and b.server.frames.is_empty())
	for found in [true, false]:
		b = Bench.new(tube)
		b.tap("a")
		edit = Bench.new(tube, b.server.feature("frame-1"), b.server)
		edit.run.new_id = func() -> String: return "src-9"
		b.server.frames.clear()
		if found:
			b.server.after = func(call: String) -> Variant: return b.server.no_answer if call.begins_with("create") else null
		else:
			b.server.before = func(call: String) -> Variant: return b.server.no_answer if call.begins_with("create") else null
		edit.tap("c")
		await edit.run.settled()
		b.server.after = Callable()
		b.server.before = Callable()
		same("Cancel after making it again got no answer (made: %s)" % found, [await edit.run.cancel(), b.stored()], [true, ["a"] if found else ["no frame"]])
