extends Node3D
## The closed 3D sketches of the part on the table, drawn on it: one mesh, a child of the part's copy, from the rows of the BUILD tree (each has its whole sketch in
## it). It follows the rows' eye and the rollback bar, and is made again only when what it shows changes. The one that is open is drawn by view.gd.

const G := preload("res://scripts/design_table/sketch3d/geometry.gd")
const State := preload("res://scripts/design_table/sketch3d/state.gd")
const Bends := preload("res://scripts/design_table/sketch3d/bends.gd")
const Strokes := preload("res://scripts/design_table/sketch3d/strokes.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
const SketchPicks := preload("res://scripts/design_table/sketch_picks.gd")
const TYPE := "sketch_3d"

var shown: Array = [] ## the feature ids that are drawn
var built := 0 ## how often the mesh was made (the tests read it)
var _node: MeshInstance3D
var _places := PackedVector3Array()
var _key := []


func _init() -> void:
	name = "RestSketches3D"
	_node = Strokes.node("Lines", Strokes.material(true, 1))
	add_child(_node)


static func ways_of(row: Dictionary) -> Array:
	## Each line of the sketch in a BUILD tree row: [its places (Vector3), whether it is a helper]. [] for a row without a sketch in it.
	if not row.get("state") is Dictionary:
		return []
	var state: State = State.from_json(row["state"])
	var bent := {} if state.bends.is_empty() else Bends.bent_lines(state, Bends.round_corners(state))
	var out := []
	for l in state.lines:
		var way: Array = bent[l["id"]] if bent.has(l["id"]) else state.ends_of(l)
		if way.size() > 1:
			out.append([way.map(G.vec), l.get("construction", false)])
	return out


static func segments_of(row: Dictionary) -> PackedVector3Array:
	## The same as pairs of ends.
	var out := PackedVector3Array()
	for one in ways_of(row):
		for i in range(1, one[0].size()):
			out.append_array([one[0][i - 1], one[0][i]])
	return out


func places() -> PackedVector3Array:
	## The lines that are drawn, as pairs of ends.
	return _places


func show_rows(features: Array, hidden: Array, open_id: String) -> void:
	var rows := features.filter(func(f: Dictionary) -> bool: return str(f.get("type", "")) == TYPE and str(f["id"]) != open_id and not hidden.has(str(f["id"])))
	# (the rows are read again as a whole, so the same sketch comes as another dictionary: they are compared by what is in them)
	var key := rows.map(func(f: Dictionary) -> Array: return [str(f["id"]), f.get("state")])
	if key == _key:
		return
	_key = key
	shown = rows.map(func(f: Dictionary) -> String: return str(f["id"]))
	var s := Strokes.new()
	_places.clear()
	for row in rows:
		_places.append_array(segments_of(row))
		for one in ways_of(row):
			s.path(one[0], SketchPicks.BASE_COLOUR, Feel.CONSTRUCTION_WIDTH if one[1] else Feel.AT_REST_WIDTH, Feel.DASH if one[1] else 0.0)
	s.put_in(_node)
	built += 1
