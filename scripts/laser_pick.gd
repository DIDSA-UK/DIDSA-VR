extends RefCounted
## The laser's ray test against parts' real collision geometry, and "what would a pick take there", shared by
## everything that aims at a part: controller.gd (select, shoot-to-hide, Mates, Measure) and the design table
## (choosing a sketch plane, picking edges for a fillet). One copy of the ray loop, so a fix to it fixes all of them.
##
## A part is the PARENT of the StaticBody3D that create_trimesh_collision() adds. The caller's `classify` says
## what to do with each part the ray meets, nearest first:
##   HIT    this is the one: return it
##   SKIP   click-through (a hidden or held part): carry on to whatever is behind it
##   BLOCK  something solid that is not a target: stop, nothing was hit
## so a table copy or a panel in front of an arena part really does shield it.

const TopologyPick := preload("res://scripts/topology_pick.gd")
const WorldSketches := preload("res://scripts/world_sketches.gd")
const CutBox := preload("res://scripts/design_table/cut_box.gd")

const HIT := 0
const SKIP := 1
const BLOCK := 2
const MAX_SKIPS := 8 ## generous, so a stack of hidden / held parts can't loop forever


static func ray(world: World3D, origin: Vector3, direction: Vector3, max_distance: float, classify: Callable, mask: int = 0xFFFFFFFF, point_filter: Callable = Callable()) -> Dictionary:
	## {} if nothing was hit, else {part, point (world), face_index, normal (world), distance}.
	## `point_filter(part, world_point) -> bool`, if given, is asked about each HIT-classified hit: false means that spot is not visible (a room's
	## clip cut it away) so the ray carries on through it, exactly like SKIP (room_registry.gd's part_visible_at).
	var met := _walk(world, origin, direction, max_distance, classify, mask, point_filter)
	return met if met.has("part") else {}


static func ray_or_line(world: World3D, parts: Array, origin: Vector3, direction: Vector3, max_distance: float, classify: Callable, point_filter: Callable = Callable()) -> Dictionary:
	## The same, and the lines of sketches count too (world_sketches.gd): what the laser would take of `parts` where a line is as good as a body. A body, or something
	## solid that is not a target, in front of the line wins.
	var met := _walk(world, origin, direction, max_distance, classify, 0xFFFFFFFF, point_filter)
	var most := float(met["distance"]) - WorldSketches.BODY_WINS if met.has("distance") else max_distance
	var line := WorldSketches.under_laser(parts, origin, direction, most, point_filter) if most > 0.0 else {}
	if line.is_empty() or line["part"] == met.get("part"):
		return met if met.has("part") else {}
	return line


static func _walk(world: World3D, origin: Vector3, direction: Vector3, max_distance: float, classify: Callable, mask: int, point_filter: Callable) -> Dictionary:
	## ray(), but something that BLOCKs is told by its {distance} alone.
	var space_state := world.direct_space_state
	var excluded: Array[RID] = []
	var shield := INF ## how far off something solid is that is cut off where the ray first meets it (the design table's copy)
	for _attempt in MAX_SKIPS:
		var query := PhysicsRayQueryParameters3D.create(origin, origin + direction * max_distance, mask)
		query.exclude = excluded
		var result := space_state.intersect_ray(query)
		if result.is_empty():
			break
		var collider: Object = result.get("collider")
		var part: Node3D = collider.get_parent() if collider is StaticBody3D else null
		var verdict: int = int(classify.call(part)) if part != null else BLOCK
		if verdict == BLOCK:
			var cut: CutBox = part.get_meta(CutBox.META) if part != null and part.has_meta(CutBox.META) else null
			if cut == null or cut.contains(result.get("position")):
				return {"distance": minf(shield, origin.distance_to(result["position"]))}
			excluded.append((collider as StaticBody3D).get_rid()) # what is cut off is not there: on to what is behind it, or to what is left of it
			shield = _within(space_state, cut, origin, direction, max_distance, (collider as CollisionObject3D).collision_layer).get("distance", INF)
			continue
		if verdict == SKIP:
			excluded.append((collider as StaticBody3D).get_rid())
			continue
		var point: Vector3 = result.get("position")
		if point_filter.is_valid() and not bool(point_filter.call(part, point)):
			excluded.append((collider as StaticBody3D).get_rid())
			continue
		if origin.distance_to(point) > shield:
			break
		return {"part": part, "point": point, "face_index": result.get("face_index", -1),
			"normal": result.get("normal", Vector3.ZERO), "distance": origin.distance_to(point)}
	return {"distance": shield} if shield < INF else {}


static func ray_in(world: World3D, cut: CutBox, origin: Vector3, direction: Vector3, max_distance: float, mask: int) -> Dictionary:
	## The same for one thing that is cut off at a box, alone on its `mask`: the first place on it that is in the box.
	var result := _within(world.direct_space_state, cut, origin, direction, max_distance, mask)
	if result.is_empty() or not result.get("collider") is StaticBody3D:
		return {}
	return {"part": result["collider"].get_parent(), "point": result["position"], "face_index": result.get("face_index", -1), "normal": result.get("normal", Vector3.ZERO), "distance": result["distance"]}


static func _within(space_state: PhysicsDirectSpaceState3D, cut: CutBox, origin: Vector3, direction: Vector3, max_distance: float, mask: int) -> Dictionary:
	var t := cut.span(origin, direction)
	t.y = minf(t.y, max_distance)
	if t.x >= t.y:
		return {}
	var result := space_state.intersect_ray(PhysicsRayQueryParameters3D.create(origin + direction * t.x, origin + direction * t.y, mask))
	if not result.is_empty():
		result["distance"] = origin.distance_to(result["position"])
	return result


static func entity_for(part: Node3D, hit: Dictionary, origin: Vector3, mates_only: bool = false) -> Dictionary:
	## What a pick at this ray hit would take: a vertex, an edge or the face (topology_pick.gd). {} if the
	## part has no face identity. `mates_only`: only edges a mate can use are candidates.
	if part == null or not hit.has("point"):
		return {}
	var distance := origin.distance_to(hit["point"])
	return TopologyPick.pick(part, int(hit.get("face_index", -1)), hit["point"], TopologyPick.reach_for(part as MeshInstance3D, distance), mates_only)
