extends Node3D
## The closed 3D sketches of the part on the table, drawn on it: one mesh, a child of the part's copy, from the rows of the BUILD tree (each has its whole sketch in
## it). It follows the rows' eye and the rollback bar, and is made again only when what it shows changes. The one that is open is drawn by view.gd.

const AsPicks := preload("res://scripts/design_table/sketch3d/as_picks.gd")
const Strokes := preload("res://scripts/design_table/sketch3d/strokes.gd")
const Feel := preload("res://scripts/design_table/sketch3d/feel.gd")
const SketchPicks := preload("res://scripts/design_table/sketch_picks.gd")

var shown: Array = [] ## the feature ids that are drawn
var lines: Array = [] ## their lines and their points, for the tools that take one (as_picks.gd)
var points: Array = []
var built := 0 ## how often the mesh was made (the tests read it)
var _node: MeshInstance3D
var _key := []


func _init() -> void:
	name = "RestSketches3D"
	_node = Strokes.node("Lines", Strokes.material(true, 1))
	add_child(_node)


static func segments_of(row: Dictionary) -> PackedVector3Array:
	## Its lines as pairs of ends.
	var out := PackedVector3Array()
	for one in AsPicks.lines_of(row):
		out.append_array(one["points"])
	return out


func show_rows(features: Array, hidden: Array, open_id: String) -> void:
	var rows := features.filter(func(f: Dictionary) -> bool: return f.get("type") == AsPicks.TYPE and str(f["id"]) != open_id and not hidden.has(str(f["id"])))
	# (the rows are read again as a whole, so the same sketch comes as another dictionary: they are compared by what is in them)
	var key := rows.map(func(f: Dictionary) -> Array: return [str(f["id"]), f.get("state")])
	if key == _key:
		return
	_key = key
	shown = rows.map(func(f: Dictionary) -> String: return str(f["id"]))
	lines = []
	points = []
	var s := Strokes.new()
	for row in rows:
		points.append_array(AsPicks.points_of(row))
		for one in AsPicks.lines_of(row):
			lines.append(one)
			var way := [one["points"][0]]
			for i in range(1, one["points"].size(), 2):
				way.append(one["points"][i])
			s.path(way, SketchPicks.BASE_COLOUR, Feel.CONSTRUCTION_WIDTH if one["construction"] else Feel.AT_REST_WIDTH, Feel.DASH if one["construction"] else 0.0)
	s.put_in(_node)
	built += 1


func nearest(origin: Vector3, dir: Vector3, reach: float) -> Dictionary:
	## The line nearest to the laser, as sketch_picks.gd's.
	return SketchPicks.nearest_of(lines, get_parent(), origin, dir, reach)
